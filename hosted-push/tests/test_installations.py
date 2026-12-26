import httpx

from hosted_push.models import Installation

from .conftest import PACKAGE


def verdict(nonce: str, **changes) -> dict:
    payload = {
        "requestDetails": {"requestPackageName": PACKAGE, "nonce": nonce, "timestampMillis": "1"},
        "appIntegrity": {"appRecognitionVerdict": "PLAY_RECOGNIZED", "packageName": PACKAGE},
        "deviceIntegrity": {"deviceRecognitionVerdict": ["MEETS_DEVICE_INTEGRITY"]},
    }
    for section, values in changes.items():
        payload[section] = {**payload[section], **values}
    return {"tokenPayloadExternal": payload}


def registration(nonce: str, token: str | None = "integrity-token") -> dict:
    return {
        "nonce": nonce,
        "integrity_token": token,
        "platform": "android",
        "fcm_token": "fcm-abc",
        "locale": "de",
    }


async def test_register_with_play_integrity(make_harness):
    h = await make_harness(integrity_mode="play")
    nonce = await h.nonce()
    h.google.integrity_response = httpx.Response(200, json=verdict(nonce))
    response = await h.client.post("/v1/installations", json=registration(nonce))
    assert response.status_code == 201
    url, body = h.google.integrity_requests[0]
    assert url == f"https://playintegrity.googleapis.com/v1/{PACKAGE}:decodeIntegrityToken"
    assert body == {"integrityToken": "integrity-token"}
    # the nonce is single use
    again = await h.client.post("/v1/installations", json=registration(nonce))
    assert again.status_code == 403
    assert again.json() == {"detail": "integrity_failed"}


async def test_integrity_verdicts_are_enforced(make_harness):
    h = await make_harness(integrity_mode="play")
    bad = [
        {"requestDetails": {"requestPackageName": "com.example.other"}},
        {"requestDetails": {"nonce": "A" * 43}},
        {"appIntegrity": {"appRecognitionVerdict": "UNRECOGNIZED_VERSION"}},
        {"deviceIntegrity": {"deviceRecognitionVerdict": ["MEETS_BASIC_INTEGRITY"]}},
        {"deviceIntegrity": {"deviceRecognitionVerdict": []}},
    ]
    for changes in bad:
        nonce = await h.nonce()
        h.google.integrity_response = httpx.Response(200, json=verdict(nonce, **changes))
        response = await h.client.post("/v1/installations", json=registration(nonce))
        assert response.status_code == 403, changes
        assert response.json() == {"detail": "integrity_failed"}
    with h.ctx.sessions() as db:
        assert db.query(Installation).count() == 0


async def test_integrity_missing_token_undecodable_and_outage(make_harness):
    h = await make_harness(integrity_mode="play")
    response = await h.client.post("/v1/installations", json=registration(await h.nonce(), None))
    assert response.status_code == 403
    h.google.integrity_response = httpx.Response(400, json={"error": {}})
    response = await h.client.post("/v1/installations", json=registration(await h.nonce()))
    assert response.status_code == 403
    h.google.integrity_response = httpx.Response(503)
    response = await h.client.post("/v1/installations", json=registration(await h.nonce()))
    assert response.status_code == 503
    assert response.json() == {"detail": "integrity_unavailable"}
    assert response.headers["retry-after"] == "60"


async def test_nonce_expires(harness):
    nonce = await harness.nonce()
    harness.clock.advance(minutes=5, seconds=1)
    response = await harness.client.post("/v1/installations", json=registration(nonce))
    assert response.status_code == 403


async def test_me_patch_delete(harness):
    device = await harness.device()
    instance = await device.instance()
    me = (await device.request("GET", "/v1/installations/me")).json()
    assert me["id"] == device.id
    assert me["instance_count"] == 1
    assert me["platform"] == "android"
    assert set(me) == {"id", "platform", "locale", "created_at", "last_seen_at", "instance_count"}
    with harness.ctx.sessions() as db:
        row = db.get(Installation, device.id)
        row.gone_at = harness.clock()
        db.commit()
        old = row.fcm_token_enc
    patched = await device.request("PATCH", "/v1/installations/me", json={"fcm_token": "new", "locale": "en"})
    assert patched.status_code == 200
    assert patched.json()["locale"] == "en"
    with harness.ctx.sessions() as db:
        row = db.get(Installation, device.id)
        assert row.gone_at is None and row.fcm_token_enc != old
        assert harness.ctx.cipher.decrypt(row.fcm_token_enc, row.id) == "new"
    assert (await device.request("DELETE", "/v1/installations/me")).status_code == 204
    assert (await device.request("GET", "/v1/installations/me")).status_code == 401
    assert (await harness.hook(instance)).status_code == 202
    assert harness.google.messages == []


async def test_last_seen_is_throttled(harness):
    device = await harness.device()
    first = (await device.request("GET", "/v1/installations/me")).json()["last_seen_at"]
    harness.clock.advance(minutes=30)
    assert (await device.request("GET", "/v1/installations/me")).json()["last_seen_at"] == first
    harness.clock.advance(minutes=31)
    assert (await device.request("GET", "/v1/installations/me")).json()["last_seen_at"] != first


async def test_failed_auth_is_limited_per_ip(harness):
    device = await harness.device()
    wrong = {"Authorization": f"Bearer {device.id}.{'x' * 43}"}
    for _ in range(10):
        assert (await harness.client.get("/v1/installations/me", headers=wrong)).status_code == 401
    blocked = await harness.client.get("/v1/installations/me", headers=wrong)
    assert blocked.status_code == 429
    assert int(blocked.headers["retry-after"]) >= 1


async def test_registration_is_limited_per_ip(make_harness):
    h = await make_harness(registrations_per_hour=2)
    await h.device("a")
    await h.device("b")
    assert (await h.client.post("/v1/installations/challenge")).status_code == 429
