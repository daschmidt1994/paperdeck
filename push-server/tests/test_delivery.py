from __future__ import annotations

import json
import time
from datetime import timedelta

import httpx
import respx
from sqlalchemy import select

from app.db import utcnow
from app.delivery import deliver_now, delivery_tick
from app.events import emit_event
from app.models import Delivery, Device
from tests.conftest import make_instance, make_up_device

ENDPOINT = "https://push.example.net/up/abc123"
NTFY = "https://ntfy.example.com"


def make_ntfy_device(client, auth, **extra) -> dict:
    body = {
        "name": "Phone",
        "transport": "ntfy",
        "ntfy_server": NTFY,
        "ntfy_topic": "paperdeck-x",
        "ntfy_token": "tk_secretsecret1",
        **extra,
    }
    resp = client.post("/api/v1/devices", json=body, headers=auth)
    assert resp.status_code == 201, resp.text
    return resp.json()


def send_event(ctx, device_id: str, *, etype="test", doc_id=None, instance=None, priority="default") -> str:
    """Create an event addressed to one device; returns the delivery id."""
    with ctx.scope() as db:
        device = db.get(Device, device_id)
        event = emit_event(
            db,
            ctx,
            type=etype,
            route="device",
            device=device,
            dedup_key=f"k:{time.time_ns()}",
            doc_id=doc_id,
            instance=instance,
            priority=priority,
        )
        return db.scalar(select(Delivery.id).where(Delivery.event_id == event.id))


def delivery(ctx, delivery_id: str) -> Delivery:
    with ctx.scope() as db:
        row = db.get(Delivery, delivery_id)
        db.expunge(row)
        return row


async def test_unifiedpush_encryption_round_trip(client, auth, ctx, push_keys):
    dev = make_up_device(client, auth, push_keys)
    did = send_event(ctx, dev["id"], etype="document_added", doc_id=42, priority="high")
    with respx.mock() as router:
        route = router.post(ENDPOINT).respond(201)
        assert await deliver_now(ctx, did) == "sent"
    request = route.calls.last.request
    assert request.headers["content-encoding"] == "aes128gcm"
    assert request.headers["urgency"] == "high"
    assert request.headers["authorization"].startswith("vapid ")
    plain = json.loads(push_keys.decrypt(request.content))
    assert (
        plain["v"] == 1
        and plain["type"] == "document_added"
        and plain["doc"] == 42
        and plain["prio"] == "high"
    )
    assert "title" not in plain and len(request.content) < 4096
    row = delivery(ctx, did)
    assert row.status == "sent" and row.attempts == 1 and row.sent_at is not None
    with ctx.scope() as db:
        assert db.get(Device, dev["id"]).last_success_at is not None


async def test_unifiedpush_title_only_with_full_privacy(client, auth, ctx, push_keys):
    from tests.fake_paperless import FakePaperless

    inst_json = make_instance(client, auth)
    dev = make_up_device(client, auth, push_keys, privacy="full")
    from app.models import Instance

    with ctx.scope() as db:
        inst = db.get(Instance, inst_json["id"])
        db.expunge(inst)
    did = send_event(ctx, dev["id"], etype="document_added", doc_id=7, instance=inst)
    with respx.mock(assert_all_called=False) as router:
        FakePaperless(router).add_doc(7)
        route = router.post(ENDPOINT).respond(201)
        assert await deliver_now(ctx, did) == "sent"
    assert json.loads(push_keys.decrypt(route.calls.last.request.content))["title"] == "Secret title 7"


async def test_unifiedpush_410_marks_endpoint_gone(client, auth, ctx, push_keys):
    dev = make_up_device(client, auth, push_keys)
    did = send_event(ctx, dev["id"])
    with respx.mock() as router:
        router.post(ENDPOINT).respond(410)
        assert await deliver_now(ctx, did) == "failed"
    assert delivery(ctx, did).next_attempt_at is None
    with ctx.scope() as db:
        assert db.get(Device, dev["id"]).endpoint_gone is True
    # a gone device receives no further deliveries
    with ctx.scope() as db:
        event = emit_event(db, ctx, type="test", route="all", dedup_key="after-gone")
        assert db.scalars(select(Delivery).where(Delivery.event_id == event.id)).all() == []


async def test_unifiedpush_404_marks_endpoint_gone(client, auth, ctx, push_keys):
    dev = make_up_device(client, auth, push_keys)
    did = send_event(ctx, dev["id"])
    with respx.mock() as router:
        router.post(ENDPOINT).respond(404)
        assert await deliver_now(ctx, did) == "failed"
    with ctx.scope() as db:
        assert db.get(Device, dev["id"]).endpoint_gone is True


async def test_retry_with_exponential_backoff_then_give_up(client, auth, ctx, push_keys, settings):
    dev = make_up_device(client, auth, push_keys)
    did = send_event(ctx, dev["id"])
    delays = []
    with respx.mock() as router:
        router.post(ENDPOINT).respond(503)
        for attempt in range(1, settings.max_delivery_attempts):
            assert await deliver_now(ctx, did) == "pending"
            row = delivery(ctx, did)
            assert row.attempts == attempt and row.status == "pending"
            delays.append((row.next_attempt_at - utcnow()).total_seconds())
            with ctx.scope() as db:  # make it due again
                db.get(Delivery, did).next_attempt_at = utcnow()
        assert await deliver_now(ctx, did) == "failed"
    assert all(b > a for a, b in zip(delays, delays[1:], strict=False)), delays
    assert 20 < delays[0] < 40
    row = delivery(ctx, did)
    assert row.status == "failed" and row.attempts == settings.max_delivery_attempts
    assert "503" in row.last_error
    with ctx.scope() as db:  # a transient failure must not disable the device
        assert db.get(Device, dev["id"]).endpoint_gone is False


async def test_429_retry_after_is_honoured(client, auth, ctx, push_keys):
    dev = make_up_device(client, auth, push_keys)
    did = send_event(ctx, dev["id"])
    with respx.mock() as router:
        router.post(ENDPOINT).respond(429, headers={"Retry-After": "900"})
        assert await deliver_now(ctx, did) == "pending"
    assert (delivery(ctx, did).next_attempt_at - utcnow()) > timedelta(seconds=800)


async def test_network_error_is_retried(client, auth, ctx, push_keys):
    dev = make_up_device(client, auth, push_keys)
    did = send_event(ctx, dev["id"])
    with respx.mock() as router:
        router.post(ENDPOINT).mock(side_effect=httpx.ConnectError("boom"))
        assert await deliver_now(ctx, did) == "pending"
    assert "ConnectError" in delivery(ctx, did).last_error


async def test_permanent_rejection_is_not_retried(client, auth, ctx, push_keys):
    dev = make_up_device(client, auth, push_keys)
    did = send_event(ctx, dev["id"])
    with respx.mock() as router:
        router.post(ENDPOINT).respond(400)
        assert await deliver_now(ctx, did) == "failed"
    assert delivery(ctx, did).attempts == 1


async def test_ntfy_publish(client, auth, ctx):
    dev = make_ntfy_device(client, auth)
    did = send_event(ctx, dev["id"], etype="document_added", doc_id=5, priority="urgent")
    with respx.mock() as router:
        route = router.post(NTFY).respond(200, json={"id": "x"})
        assert await deliver_now(ctx, did) == "sent"
    request = route.calls.last.request
    assert request.headers["authorization"] == "Bearer tk_secretsecret1"
    body = json.loads(request.content)
    assert body["topic"] == "paperdeck-x" and body["priority"] == 5
    assert body["click"].startswith("paperdeck://document/5")
    assert "Secret" not in request.content.decode()


async def test_ntfy_hidden_privacy_has_no_click_target(client, auth, ctx):
    dev = make_ntfy_device(client, auth, privacy="hidden")
    did = send_event(ctx, dev["id"], etype="document_added", doc_id=5)
    with respx.mock() as router:
        route = router.post(NTFY).respond(200, json={})
        await deliver_now(ctx, did)
    body = json.loads(route.calls.last.request.content)
    assert "click" not in body and body["message"] == "New notification"


async def test_ntfy_wrong_url_fails_permanently_without_disabling_device(client, auth, ctx):
    dev = make_ntfy_device(client, auth)
    did = send_event(ctx, dev["id"])
    with respx.mock() as router:
        router.post(NTFY).respond(404)
        assert await deliver_now(ctx, did) == "failed"
    assert "check the server URL" in delivery(ctx, did).last_error


async def test_ntfy_without_server_fails_with_hint(client, auth, ctx):
    resp = client.post(
        "/api/v1/devices", json={"name": "P", "transport": "ntfy", "ntfy_topic": "t-opic"}, headers=auth
    )
    assert resp.status_code == 201, resp.text
    did = send_event(ctx, resp.json()["id"])
    assert await deliver_now(ctx, did) == "failed"
    assert "no ntfy server" in delivery(ctx, did).last_error


async def test_delivery_tick_sends_only_due_deliveries(client, auth, ctx, push_keys):
    dev = make_up_device(client, auth, push_keys)
    due = send_event(ctx, dev["id"])
    later = send_event(ctx, dev["id"])
    with ctx.scope() as db:
        db.get(Delivery, later).next_attempt_at = utcnow() + timedelta(hours=1)
    with respx.mock() as router:
        route = router.post(ENDPOINT).respond(201)
        assert await delivery_tick(ctx) == 1
        assert route.call_count == 1
        assert await delivery_tick(ctx) == 0  # nothing else is due; the sent one is not re-sent
    assert delivery(ctx, due).status == "sent" and delivery(ctx, later).status == "pending"


async def test_disabled_device_suppresses_delivery(client, auth, ctx, push_keys):
    dev = make_up_device(client, auth, push_keys)
    did = send_event(ctx, dev["id"])
    client.patch(f"/api/v1/devices/{dev['id']}", json={"enabled": False}, headers=auth)
    with respx.mock(assert_all_called=False) as router:
        route = router.post(ENDPOINT).respond(201)
        assert await deliver_now(ctx, did) is None
        assert route.call_count == 0
    assert delivery(ctx, did).status == "suppressed"


def test_test_endpoint_reports_push_service_error(client, auth, push_keys):
    dev = make_up_device(client, auth, push_keys)
    with respx.mock() as router:
        router.post(ENDPOINT).respond(503)
        result = client.post(f"/api/v1/devices/{dev['id']}/test", headers=auth).json()
    assert result["status"] == "pending" and "503" in result["error"]
