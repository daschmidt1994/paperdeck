"""Tests for APNs and FCM native push providers."""

from __future__ import annotations

import json
import time
from unittest.mock import AsyncMock, MagicMock, patch

import respx
from fastapi.testclient import TestClient

from app.delivery import deliver_now


def make_apns_device(client: TestClient, auth: dict[str, str], **extra) -> dict:
    body = {
        "name": "iPhone",
        "platform": "ios",
        "transport": "apns",
        "apns_token": "deadbeef1234567890abcdef12345678",
        "apns_environment": "sandbox",
        **extra,
    }
    resp = client.post("/api/v1/devices", json=body, headers=auth)
    assert resp.status_code == 201, resp.text
    return resp.json()


def _send_event(ctx, device_id: str, etype="test", doc_id=None, priority="default") -> str:
    from sqlalchemy import select

    from app.events import emit_event
    from app.models import Delivery, Device

    with ctx.scope() as db:
        device = db.get(Device, device_id)
        event = emit_event(
            db, ctx, type=etype, route="device", device=device,
            dedup_key=f"native-k:{time.time_ns()}", doc_id=doc_id,
            instance=None, priority=priority,
        )
        return db.scalar(select(Delivery.id).where(Delivery.event_id == event.id))


# -------------------------------------------------------------------------- status

def test_status_includes_transports(client, auth):
    status = client.get("/api/v1/status", headers=auth).json()
    assert set(status["transports"]) == {"unifiedpush", "ntfy", "apns", "fcm"}


# -------------------------------------------------------------------------- APNs validation

def test_apns_requires_token(client, auth):
    bad = client.post(
        "/api/v1/devices",
        json={"name": "x", "transport": "apns"},
        headers=auth,
    )
    assert bad.status_code == 422


# -------------------------------------------------------------------------- APNs delivery

async def test_apns_success(client, auth, ctx):
    dev = make_apns_device(client, auth)
    did = _send_event(ctx, dev["id"], etype="document_added", doc_id=42)

    from app.apns import Outcome as ApnsOutcome
    mock_provider = MagicMock()
    mock_provider.send = AsyncMock(return_value=ApnsOutcome("ok"))

    with patch("app.delivery.ApnsProvider.from_settings", return_value=mock_provider):
        with respx.mock(assert_all_called=False):
            result = await deliver_now(ctx, did)

    assert result == "sent"
    call_args = mock_provider.send.call_args
    payload_str = call_args[0][2]
    payload = json.loads(payload_str)
    assert payload["type"] == "document_added"
    assert payload["doc"] == 42


async def test_apns_410_marks_gone(client, auth, ctx):
    dev = make_apns_device(client, auth)
    did = _send_event(ctx, dev["id"])

    from app.apns import Outcome as ApnsOutcome
    mock_provider = MagicMock()
    mock_provider.send = AsyncMock(return_value=ApnsOutcome("gone", "device gone (HTTP 410)"))

    with patch("app.delivery.ApnsProvider.from_settings", return_value=mock_provider):
        with respx.mock(assert_all_called=False):
            assert await deliver_now(ctx, did) == "failed"

    from app.models import Device
    with ctx.scope() as db:
        assert db.get(Device, dev["id"]).endpoint_gone is True


async def test_apns_retry_on_5xx(client, auth, ctx):
    dev = make_apns_device(client, auth)
    did = _send_event(ctx, dev["id"])

    from app.apns import Outcome as ApnsOutcome
    mock_provider = MagicMock()
    mock_provider.send = AsyncMock(return_value=ApnsOutcome("retry", "connection failed: ConnectError"))

    with patch("app.delivery.ApnsProvider.from_settings", return_value=mock_provider):
        with respx.mock(assert_all_called=False):
            assert await deliver_now(ctx, did) == "pending"

    from app.models import Device
    with ctx.scope() as db:
        assert db.get(Device, dev["id"]).endpoint_gone is False


# -------------------------------------------------------------------------- FCM validation

def test_fcm_missing_service_account_not_rejected_at_registration(client, auth):
    """FCM devices can be registered without service account; it's configured server-side."""
    body = {
        "name": "PixelMini",
        "transport": "fcm",
        "endpoint": "reg-token-x",
    }
    resp = client.post("/api/v1/devices", json=body, headers=auth)
    assert resp.status_code == 201


# -------------------------------------------------------------------------- FCM delivery

async def test_fcm_success(client, auth, ctx):
    body = {
        "name": "Pixel",
        "transport": "fcm",
        "endpoint": "dGVzdC1mbGMtdG9rZW4",
        "fcm_service_account": json.dumps({
            "type": "service_account",
            "project_id": "test-project-123",
            "private_key_id": "key123",
            "private_key": "-----BEGIN RSA PRIVATE KEY-----\nMIIEpAIBAAKCAQEA0Z3VS5JJcds3xfn/ygWyF8PbnGy+AcY+oFCBPuEeHJFMVqOy\ndBQbLlTqNcFhXwMFj0mR5vXkNz3aM2kQ7D1g8I2S8t5KfMv0X9W2rR4U8sT6gJ3P\nz8x1qP5m3bL3dLq7J5n0T6R9vF2kM3gH8p5N3qL7dF1sT6x0R5m3bL3dLq7J5n0\n-----END RSA PRIVATE KEY-----\n",
            "client_email": "test@test-project-123.iam.gserviceaccount.com",
            "client_id": "123456789",
            "auth_uri": "https://accounts.google.com/o/oauth2/auth",
            "token_uri": "https://oauth2.googleapis.com/token",
        }),
    }
    resp = client.post("/api/v1/devices", json=body, headers=auth)
    assert resp.status_code == 201, resp.text
    dev = resp.json()

    did = _send_event(ctx, dev["id"], etype="document_added", doc_id=42)

    from app.fcm import Outcome as FCMOutcome
    mock_provider = MagicMock()
    mock_provider.send = AsyncMock(return_value=FCMOutcome("ok"))

    with patch("app.delivery.FCMProvider.from_settings", return_value=mock_provider):
        with respx.mock(assert_all_called=False):
            result = await deliver_now(ctx, did)

    assert result == "sent"
    call_args = mock_provider.send.call_args
    token = call_args[0][1]
    assert token == "dGVzdC1mbGMtdG9rZW4"
    payload = call_args[0][2]
    actual_meta = payload["message"]["data"]["meta"]
    assert json.loads(actual_meta) == {"type": "document_added", "prio": "default", "doc": "42"}, f"got: {actual_meta}"


async def test_fcm_bad_token_is_gone(client, auth, ctx):
    body = {
        "name": "PixelBad",
        "transport": "fcm",
        "endpoint": "invalid-token",
        "fcm_service_account": json.dumps({
            "type": "service_account",
            "project_id": "test-project-123",
            "private_key_id": "key123",
            "private_key": "-----BEGIN RSA PRIVATE KEY-----\nMIIEpAIBAAKCAQEA0Z3VS5JJcds3xfn/ygWyF8PbnGy+AcY+oFCBPuEeHJFMVqOy\ndBQbLlTqNcFhXwMFj0mR5vXkNz3aM2kQ7D1g8I2S8t5KfMv0X9W2rR4U8sT6gJ3P\nz8x1qP5m3bL3dLq7J5n0T6R9vF2kM3gH8p5N3qL7dF1sT6x0R5m3bL3dLq7J5n0\n-----END RSA PRIVATE KEY-----\n",
            "client_email": "test@test-project-123.iam.gserviceaccount.com",
            "client_id": "123456789",
            "auth_uri": "https://accounts.google.com/o/oauth2/auth",
            "token_uri": "https://oauth2.googleapis.com/token",
        }),
    }
    resp = client.post("/api/v1/devices", json=body, headers=auth)
    assert resp.status_code == 201
    dev = resp.json()

    did = _send_event(ctx, dev["id"])

    from app.fcm import Outcome as FCMOutcome
    mock_provider = MagicMock()
    mock_provider.send = AsyncMock(return_value=FCMOutcome("gone", "bad device token (HTTP 400)"))

    with patch("app.delivery.FCMProvider.from_settings", return_value=mock_provider):
        with respx.mock(assert_all_called=False):
            assert await deliver_now(ctx, did) == "failed"

    from app.models import Device
    with ctx.scope() as db:
        assert db.get(Device, dev["id"]).endpoint_gone is True


async def test_fcm_retry_on_429(client, auth, ctx):
    body = {
        "name": "PixelRate",
        "transport": "fcm",
        "endpoint": "rate-limited-token",
        "fcm_service_account": json.dumps({
            "type": "service_account",
            "project_id": "test-project-123",
            "private_key_id": "key123",
            "private_key": "-----BEGIN RSA PRIVATE KEY-----\nMIIEpAIBAAKCAQEA0Z3VS5JJcds3xfn/ygWyF8PbnGy+AcY+oFCBPuEeHJFMVqOy\ndBQbLlTqNcFhXwMFj0mR5vXkNz3aM2kQ7D1g8I2S8t5KfMv0X9W2rR4U8sT6gJ3P\nz8x1qP5m3bL3dLq7J5n0T6R9vF2kM3gH8p5N3qL7dF1sT6x0R5m3bL3dLq7J5n0\n-----END RSA PRIVATE KEY-----\n",
            "client_email": "test@test-project-123.iam.gserviceaccount.com",
            "client_id": "123456789",
            "auth_uri": "https://accounts.google.com/o/oauth2/auth",
            "token_uri": "https://oauth2.googleapis.com/token",
        }),
    }
    resp = client.post("/api/v1/devices", json=body, headers=auth)
    assert resp.status_code == 201
    dev = resp.json()

    did = _send_event(ctx, dev["id"])

    from app.fcm import Outcome as FCMOutcome
    mock_provider = MagicMock()
    mock_provider.send = AsyncMock(return_value=FCMOutcome("retry", "push service returned HTTP 429"))

    with patch("app.delivery.FCMProvider.from_settings", return_value=mock_provider):
        with respx.mock(assert_all_called=False):
            assert await deliver_now(ctx, did) == "pending"

    from app.models import Device
    with ctx.scope() as db:
        assert db.get(Device, dev["id"]).endpoint_gone is False
