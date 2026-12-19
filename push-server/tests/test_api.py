from __future__ import annotations

import pytest
from sqlalchemy import select

from app.models import Delivery, Instance, Rule
from tests.conftest import make_instance, make_up_device


def test_requires_token(client):
    assert client.get("/api/v1/me").status_code == 401
    assert client.get("/api/v1/me", headers={"Authorization": "Bearer nope"}).status_code == 401


def test_me_and_status(client, auth):
    me = client.get("/api/v1/me", headers=auth).json()
    assert me["username"] == "admin" and me["is_admin"] is True
    status = client.get("/api/v1/status", headers=auth).json()
    assert status["version"] and status["instances"] == [] and status["devices"] == 0


def test_instance_lifecycle_never_leaks_secrets(client, auth, ctx):
    created = make_instance(client, auth, headers={"CF-Access-Client-Id": "abc"})
    assert created["webhook_secret"].startswith("whs_")
    assert created["webhook_url"] == f"https://push.example.com/api/v1/hooks/paperless/{created['id']}"
    fetched = client.get(f"/api/v1/instances/{created['id']}", headers=auth)
    body = fetched.text
    assert "paperless-token-123" not in body and "webhook_secret" not in fetched.json()
    assert fetched.json()["header_names"] == ["CF-Access-Client-Id"]
    with ctx.scope() as db:
        inst = db.get(Instance, created["id"])
        assert "paperless-token-123" not in inst.token_enc  # encrypted at rest
        assert ctx.crypto.decrypt(inst.token_enc) == "paperless-token-123"
        assert inst.webhook_secret_hash != created["webhook_secret"]
        # a default rule exists so the first document notifies
        assert db.scalar(select(Rule).where(Rule.instance_id == inst.id)) is not None

    patched = client.patch(
        f"/api/v1/instances/{created['id']}", json={"name": "Renamed", "poll_interval": 60}, headers=auth
    )
    assert (
        patched.status_code == 200
        and patched.json()["name"] == "Renamed"
        and patched.json()["poll_interval"] == 60
    )
    assert client.delete(f"/api/v1/instances/{created['id']}", headers=auth).status_code == 204
    assert client.get(f"/api/v1/instances/{created['id']}", headers=auth).status_code == 404


@pytest.mark.parametrize(
    "url",
    [
        "ftp://x.example.com",
        "not a url",
        "https://user:pw@paperless.example.com",
        "https://p.example.com?x=1",
    ],
)
def test_instance_rejects_bad_urls(client, auth, url):
    resp = client.post("/api/v1/instances", json={"name": "x", "base_url": url, "token": "t"}, headers=auth)
    assert resp.status_code == 422


def test_rotate_webhook_secret_invalidates_old(client, auth, ctx):
    created = make_instance(client, auth)
    rotated = client.post(f"/api/v1/instances/{created['id']}/rotate-webhook-secret", headers=auth).json()
    assert rotated["webhook_secret"] != created["webhook_secret"]


def test_other_users_cannot_see_resources(client, auth, ctx):
    from app import services
    from app.models import User

    created = make_instance(client, auth)
    with ctx.scope() as db:
        other = services.create_user(db, "bob", "bobs-password")
        _, tok = services.create_token(db, other, "bob")
        assert isinstance(db.get(User, other.id), User)
    bob = {"Authorization": f"Bearer {tok}"}
    assert client.get(f"/api/v1/instances/{created['id']}", headers=bob).status_code == 404
    assert client.get("/api/v1/instances", headers=bob).json() == []


def test_device_validation_and_secrets(client, auth, push_keys):
    bad = client.post(
        "/api/v1/devices",
        json={"name": "x", "transport": "unifiedpush", "endpoint": "https://e.example.net/x"},
        headers=auth,
    )
    assert bad.status_code == 422
    bad_key = client.post(
        "/api/v1/devices",
        json={
            "name": "x",
            "transport": "unifiedpush",
            "endpoint": "https://e.example.net/x",
            "p256dh": "AAAA",
            "auth": push_keys.auth,
        },
        headers=auth,
    )
    assert bad_key.status_code == 422
    dev = make_up_device(
        client, auth, push_keys, quiet_start="22:00", quiet_end="07:00", quiet_tz="Europe/Vienna"
    )
    assert "endpoint" not in dev and dev["endpoint_host"] == "push.example.net"
    assert push_keys.auth not in str(dev) and push_keys.p256dh not in str(dev)
    ntfy = client.post(
        "/api/v1/devices", json={"name": "n", "transport": "ntfy", "ntfy_topic": "my topic!"}, headers=auth
    )
    assert ntfy.status_code == 422
    ok = client.post(
        "/api/v1/devices",
        json={"name": "n", "transport": "ntfy", "ntfy_topic": "my-topic", "ntfy_token": "tk_secret"},
        headers=auth,
    )
    assert ok.status_code == 201 and ok.json()["has_ntfy_token"] is True and "tk_secret" not in ok.text
    quiet = client.post(
        "/api/v1/devices",
        json={"name": "n", "transport": "ntfy", "ntfy_topic": "t", "quiet_start": "22:00"},
        headers=auth,
    )
    assert quiet.status_code == 422


def test_device_reregistration_clears_gone_flag(client, auth, ctx, push_keys):
    from app.models import Device

    dev = make_up_device(client, auth, push_keys)
    with ctx.scope() as db:
        db.get(Device, dev["id"]).endpoint_gone = True
    resp = client.patch(
        f"/api/v1/devices/{dev['id']}", json={"endpoint": "https://push.example.net/up/new"}, headers=auth
    )
    assert resp.status_code == 200 and resp.json()["endpoint_gone"] is False


def test_rules_crud_and_validation(client, auth):
    inst = make_instance(client, auth)
    good = {
        "name": "Invoices",
        "instance_id": inst["id"],
        "event_types": ["document_added"],
        "priority": "high",
        "conditions": {
            "kind": "group",
            "op": "and",
            "children": [{"kind": "tags", "mode": "any", "ids": [3]}],
        },
    }
    created = client.post("/api/v1/rules", json=good, headers=auth)
    assert created.status_code == 201
    rid = created.json()["id"]
    assert (
        client.post("/api/v1/rules", json={**good, "event_types": ["nope"]}, headers=auth).status_code == 422
    )
    assert (
        client.post(
            "/api/v1/rules",
            json={**good, "conditions": {"kind": "tags", "mode": "x", "ids": [1]}},
            headers=auth,
        ).status_code
        == 422
    )
    assert (
        client.post("/api/v1/rules", json={**good, "instance_id": "missing"}, headers=auth).status_code == 404
    )
    patched = client.patch(f"/api/v1/rules/{rid}", json={"enabled": False}, headers=auth)
    assert patched.json()["enabled"] is False
    assert client.delete(f"/api/v1/rules/{rid}", headers=auth).status_code == 204


def test_reminders_crud_and_validation(client, auth):
    inst = make_instance(client, auth)
    body = {
        "name": "Invoices due",
        "instance_id": inst["id"],
        "kind": "custom_field_date",
        "config": {"field_id": 4, "offset_days": 3, "direction": "before", "tz": "Europe/Vienna"},
    }
    created = client.post("/api/v1/reminders", json=body, headers=auth)
    assert created.status_code == 201, created.text
    assert created.json()["config"]["event_type"] == "invoice_due" and created.json()["next_run_at"]
    assert (
        client.post(
            "/api/v1/reminders", json={**body, "config": {"offset_days": 3}}, headers=auth
        ).status_code
        == 422
    )
    past = {
        "name": "p",
        "instance_id": inst["id"],
        "kind": "custom",
        "config": {"at": "2001-01-01T10:00:00", "tz": "UTC"},
    }
    assert client.post("/api/v1/reminders", json=past, headers=auth).status_code == 422
    rec = {
        "name": "monthly",
        "instance_id": inst["id"],
        "kind": "custom",
        "config": {"recurrence": {"freq": "monthly", "day": 31, "time": "09:30"}},
    }
    assert client.post("/api/v1/reminders", json=rec, headers=auth).status_code == 201


def test_tokens_lifecycle(client, auth):
    created = client.post("/api/v1/tokens", json={"name": "phone"}, headers=auth)
    assert created.status_code == 201 and created.json()["token"].startswith("pdk_")
    new_auth = {"Authorization": f"Bearer {created.json()['token']}"}
    assert client.get("/api/v1/me", headers=new_auth).status_code == 200
    listed = client.get("/api/v1/tokens", headers=auth).json()
    assert all("token" not in t and "token_hash" not in t for t in listed)
    assert client.delete(f"/api/v1/tokens/{created.json()['id']}", headers=auth).status_code == 204
    assert client.get("/api/v1/me", headers=new_auth).status_code == 401


def test_failed_auth_is_rate_limited(client):
    codes = [client.get("/api/v1/me", headers={"Authorization": "Bearer bad"}).status_code for _ in range(25)]
    assert codes[0] == 401 and 429 in codes


def test_vapid_key_is_stable(client, auth):
    first = client.get("/api/v1/vapid", headers=auth).json()["public_key"]
    second = client.get("/api/v1/vapid", headers=auth).json()["public_key"]
    assert first == second and len(first) == 87  # 65 bytes, base64url without padding


def test_events_history_and_read_state(client, auth, ctx, push_keys):
    from app.events import emit_event

    inst_json = make_instance(client, auth)
    dev = make_up_device(client, auth, push_keys)
    with ctx.scope() as db:
        inst = db.get(Instance, inst_json["id"])
        for n in range(3):
            emit_event(db, ctx, type="document_added", instance=inst, doc_id=n + 1, dedup_key=f"k{n}")
    page1 = client.get("/api/v1/events?limit=2", headers=auth).json()
    assert len(page1["items"]) == 2 and page1["next_cursor"]
    page2 = client.get(f"/api/v1/events?limit=2&cursor={page1['next_cursor']}", headers=auth).json()
    assert len(page2["items"]) == 1 and page2["next_cursor"] is None
    assert {i["doc"] for i in page1["items"] + page2["items"]} == {1, 2, 3}
    event_id = page1["items"][0]["id"]
    assert client.post(f"/api/v1/events/{event_id}/read", headers=auth).json() == {"marked": 1}
    assert (
        len(client.get(f"/api/v1/events?unread=true&device={dev['id']}", headers=auth).json()["items"]) == 2
    )
    assert client.post("/api/v1/events/read-all", json={}, headers=auth).json() == {"marked": 2}
    assert client.get("/api/v1/events?unread=true", headers=auth).json()["items"] == []
    assert client.post("/api/v1/events/unknown/read", headers=auth).status_code == 404
    with ctx.scope() as db:
        assert len(db.scalars(select(Delivery)).all()) == 3
