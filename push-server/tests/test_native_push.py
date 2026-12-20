"""Exercise the actual signing and delivery paths without contacting Apple or Google."""

import json
import time
from urllib.parse import parse_qs

import pytest
import respx
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, padding, rsa, utils

from app.delivery import deliver_now
from app.fcm import TOKEN_URL
from app.models import Device, User
from app.security import b64url_decode
from tests.test_delivery import delivery, send_event

APNS = "ab" * 32
FCM = "registration:private"
DEVICES = "/api/v1/devices"
APPLE = f"https://api.push.apple.com/3/device/{APNS}"
GOOGLE = "https://fcm.googleapis.com/v1/projects/project/messages:send"


def pem(key):
    return key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    ).decode()


@pytest.fixture
def native(settings):
    apple = ec.generate_private_key(ec.SECP256R1())
    google = rsa.generate_private_key(65537, 2048)
    settings.ntfy_url = "https://ntfy.example.org"
    settings.apns_key = pem(apple)
    settings.apns_team_id = "team"
    settings.apns_key_id = "kid"
    settings.fcm_service_account_json = json.dumps(
        {"client_email": "test@example.com", "project_id": "project", "private_key": pem(google)}
    )
    return apple.public_key(), google.public_key()


def body(transport):
    return {
        "transport": transport,
        "name": "phone",
        f"{transport}_token": APNS if transport == "apns" else FCM,
    }


def test_disabled(client, auth):
    assert client.get("/api/v1/status", headers=auth).json()["transports"] == ["unifiedpush", "ntfy"]
    for transport in ("apns", "fcm"):
        assert client.post(DEVICES, headers=auth, json=body(transport)).status_code == 422


def test_registration(native, client, auth, ctx):
    assert client.get("/api/v1/status", headers=auth).json()["transports"] == [
        "unifiedpush",
        "ntfy",
        "apns",
        "fcm",
    ]
    for extra in (
        {"apns_key_file": "/etc/hosts"},
        {"fcm_service_account": "bad"},
        {"apns_token": "not hex"},
        {"endpoint": FCM},
    ):
        assert client.post(DEVICES, headers=auth, json=body("apns") | extra).status_code == 422
    for transport in ("apns", "fcm"):
        result = client.post(DEVICES, headers=auth, json=body(transport))
        assert result.status_code == 201
        token = body(transport)[f"{transport}_token"]
        assert token not in result.text
        with ctx.scope() as db:
            device = db.get(Device, result.json()["id"])
            encrypted = getattr(device, f"{transport}_token_enc")
            assert device.endpoint is None and encrypted != token and ctx.crypto.decrypt(encrypted) == token


async def test_apns(native, client, auth, ctx, admin_id):
    with ctx.scope() as db:
        db.get(User, admin_id).locale = "de"
    device = client.post(DEVICES, headers=auth, json=body("apns") | {"apns_environment": "sandbox"}).json()[
        "id"
    ]
    with respx.mock() as router:
        route = router.post(APPLE.replace("api.", "api.sandbox.")).respond(200)
        for _ in range(2):
            did = send_event(ctx, device, etype="document_added", doc_id=7)
            assert await deliver_now(ctx, did) == "sent"
    request = route.calls.last.request
    h = request.headers
    assert h["authorization"] == route.calls[0].request.headers["authorization"]
    header, claims, sig = h["authorization"].split()[1].split(".")
    assert json.loads(b64url_decode(header)) == {"alg": "ES256", "kid": "kid"}
    assert json.loads(b64url_decode(claims))["iss"] == "team"
    raw = b64url_decode(sig)
    assert len(raw) == 64
    native[0].verify(
        utils.encode_dss_signature(int.from_bytes(raw[:32]), int.from_bytes(raw[32:])),
        f"{header}.{claims}".encode(),
        ec.ECDSA(hashes.SHA256()),
    )
    payload = json.loads(request.content)
    assert payload["aps"]["alert"] == "Neues Dokument" and payload["doc"] == 7
    assert payload["id"] == h["apns-collapse-id"] == delivery(ctx, did).event_id
    assert h["apns-push-type"] == "alert" and h["apns-priority"] == "10"
    assert h["apns-topic"] == ctx.settings.apns_topic and int(h["apns-expiration"]) > time.time()


async def test_fcm(native, client, auth, ctx):
    device = client.post(DEVICES, headers=auth, json=body("fcm")).json()["id"]
    with respx.mock() as router:
        oauth = router.post(TOKEN_URL).respond(200, json={"access_token": "access", "expires_in": 3600})
        route = router.post(GOOGLE).respond(200)
        for _ in range(2):
            did = send_event(ctx, device, doc_id=9)
            assert await deliver_now(ctx, did) == "sent"
    assert oauth.call_count == 1
    header, claims, sig = parse_qs(oauth.calls.last.request.content.decode())["assertion"][0].split(".")
    native[1].verify(b64url_decode(sig), f"{header}.{claims}".encode(), padding.PKCS1v15(), hashes.SHA256())
    assert json.loads(b64url_decode(header))["alg"] == "RS256"
    assert json.loads(b64url_decode(claims))["aud"] == TOKEN_URL
    request = route.calls.last.request
    assert request.headers["authorization"] == "Bearer access"
    message = json.loads(request.content)["message"]
    assert message["token"] == FCM and "notification" not in message
    assert message["android"] == {"priority": "high", "ttl": "86400s"}
    assert message["data"]["id"] == delivery(ctx, did).event_id and message["data"]["doc"] == "9"


@pytest.mark.parametrize(
    ("transport", "code", "reason", "expected"),
    [
        ("apns", 410, "", "gone"),
        ("apns", 400, "BadDeviceToken", "gone"),
        ("apns", 400, "Unregistered", "gone"),
        ("fcm", 404, "UNREGISTERED", "gone"),
        ("fcm", 404, "NOT_FOUND", "gone"),
        ("fcm", 400, "INVALID_ARGUMENT", "gone"),
        ("fcm", 400, "bad data", "failed"),
        ("apns", 429, "", "pending"),
        ("apns", 503, "", "pending"),
        ("fcm", 429, "", "pending"),
        ("fcm", 500, "", "pending"),
    ],
)
async def test_delivery_errors(native, client, auth, ctx, transport, code, reason, expected):
    device = client.post(DEVICES, headers=auth, json=body(transport) | {"privacy": "hidden"}).json()["id"]
    with respx.mock() as router:
        if transport == "fcm":
            router.post(TOKEN_URL).respond(200, json={"access_token": "access"})
            error = (
                {"status": "INVALID_ARGUMENT", "message": reason}
                if reason == "bad data"
                else {"status": reason, "message": "Invalid registration token"}
            )
            route = router.post(GOOGLE).respond(code, json={"error": error})
        else:
            route = router.post(APPLE).respond(code, json={"reason": reason})
        did = send_event(ctx, device, etype="document_added", doc_id=9)
        assert await deliver_now(ctx, did) == ("failed" if expected == "gone" else expected)
    assert (
        b'"doc"' not in route.calls.last.request.content
        and b"document_added" not in route.calls.last.request.content
    )
    with ctx.scope() as db:
        assert db.get(Device, device).endpoint_gone == (expected == "gone")
    if expected == "gone":
        patch = {f"{transport}_token": body(transport)[f"{transport}_token"]}
        assert not client.patch(f"{DEVICES}/{device}", headers=auth, json=patch).json()["endpoint_gone"]
