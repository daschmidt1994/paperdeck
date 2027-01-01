from __future__ import annotations

import time

import respx
from sqlalchemy import select

from app.hooks import extract_doc_id
from app.models import Delivery, Event
from app.sync import poll_instance, process_webhook_document
from tests.conftest import make_instance, make_up_device
from tests.fake_paperless import FakePaperless


def hook(client, inst, secret, body=None, headers=None, **kw):
    h = {"X-Paperdeck-Secret": secret} if secret is not None else {}
    h.update(headers or {})
    return client.post(
        f"/api/v1/hooks/paperless/{inst['id']}",
        json=body if body is not None else {"doc_id": "7"},
        headers=h,
        **kw,
    )


def wait_for(predicate, timeout=5.0):
    end = time.time() + timeout
    while time.time() < end:
        if predicate():
            return True
        time.sleep(0.05)
    return False


def test_extract_doc_id():
    assert extract_doc_id({"doc_id": "42"}) == 42
    assert extract_doc_id({"doc_id": "", "doc_url": "https://p.example.com/documents/17/details"}) == 17
    assert extract_doc_id({"document_id": 5}) == 5
    assert extract_doc_id({"doc_url": "https://p.example.com/"}) is None
    assert extract_doc_id({"doc_id": "abc"}) is None


def test_rejects_bad_secret_and_unknown_instance(client, auth):
    inst = make_instance(client, auth)
    assert hook(client, inst, None).status_code == 401
    assert hook(client, inst, "whs_wrong").status_code == 401
    assert (
        client.post(
            "/api/v1/hooks/paperless/does-not-exist",
            json={"doc_id": 1},
            headers={"X-Paperdeck-Secret": inst["webhook_secret"]},
        ).status_code
        == 401
    )
    # the API token is not a valid webhook credential
    assert hook(client, inst, auth["Authorization"].removeprefix("Bearer ")).status_code == 401


def test_rejects_payload_without_document(client, auth):
    inst = make_instance(client, auth)
    assert hook(client, inst, inst["webhook_secret"], body={"nothing": 1}).status_code == 422
    big = client.post(
        f"/api/v1/hooks/paperless/{inst['id']}",
        content=b"x" * 20000,
        headers={"X-Paperdeck-Secret": inst["webhook_secret"], "content-type": "application/json"},
    )
    assert big.status_code == 413


def test_disabled_instance_rejects(client, auth):
    inst = make_instance(client, auth)
    client.patch(f"/api/v1/instances/{inst['id']}", json={"enabled": False}, headers=auth)
    assert hook(client, inst, inst["webhook_secret"]).status_code == 401


def test_rotated_secret_replaces_old(client, auth):
    inst = make_instance(client, auth)
    new = client.post(f"/api/v1/instances/{inst['id']}/rotate-webhook-secret", headers=auth).json()[
        "webhook_secret"
    ]
    assert hook(client, inst, inst["webhook_secret"]).status_code == 401
    with respx.mock(assert_all_called=False) as router:
        FakePaperless(router).add_doc(7)
        assert hook(client, inst, new).status_code == 202


def test_webhook_is_rate_limited(client, auth):
    inst = make_instance(client, auth)
    codes = [hook(client, inst, "whs_bad").status_code for _ in range(70)]
    assert 429 in codes


def test_webhook_emits_events_once(client, auth, ctx, push_keys):
    inst = make_instance(client, auth)
    make_up_device(client, auth, push_keys)
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(7, [5])
        # accepts JSON, form encoded bodies and a doc_url instead of an id
        assert (
            hook(
                client,
                inst,
                inst["webhook_secret"],
                body={"doc_id": "7", "doc_url": "https://x/documents/7/details"},
            ).status_code
            == 202
        )
        assert wait_for(lambda: _types(ctx) == ["document_inbox"])
        for _ in range(2):  # Paperless fires "updated" webhooks too: same document state, no new events
            assert (
                hook(
                    client, inst, inst["webhook_secret"], body={"doc_url": "https://x/documents/7/details"}
                ).status_code
                == 202
            )
        time.sleep(0.5)
        assert _types(ctx) == ["document_inbox"]
        fake.edit_doc(7, tags=[7])
        r = client.post(
            f"/api/v1/hooks/paperless/{inst['id']}",
            data={"doc_id": "7"},
            headers={"X-Paperdeck-Secret": inst["webhook_secret"]},
        )
        assert r.status_code == 202
        assert wait_for(lambda: "tag_added" in _types(ctx) and "tag_removed" in _types(ctx))
        with ctx.scope() as db:
            from app.models import Instance

            assert "last_webhook_at" in db.get(Instance, inst["id"]).state


async def test_webhook_followed_by_poll_is_one_event(client, auth, ctx, push_keys):
    inst = make_instance(client, auth)
    make_up_device(client, auth, push_keys)
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1)
        await poll_instance(ctx, inst["id"])  # baseline
        fake.add_doc(7, [5])
        await process_webhook_document(ctx, inst["id"], 7)
        await poll_instance(ctx, inst["id"])
    assert _types(ctx) == ["document_inbox"]
    with ctx.scope() as db:
        assert len(db.scalars(select(Delivery)).all()) == 1


def _types(ctx):
    with ctx.scope() as db:
        return [e.type for e in db.scalars(select(Event).order_by(Event.created_at, Event.id)).all()]


def test_webhook_failure_is_recorded_not_raised(client, auth, ctx):
    from app.models import ErrorLog

    inst = make_instance(client, auth)
    with respx.mock(assert_all_called=False) as router:
        FakePaperless(router).down = True
        assert hook(client, inst, inst["webhook_secret"]).status_code == 202
        assert wait_for(lambda: _error_count(ctx) > 0)
    with ctx.scope() as db:
        row = db.scalars(select(ErrorLog)).first()
    assert row.component == "webhook" and "paperless-token-123" not in row.message


def test_webhook_for_invisible_document_is_skipped_without_error(client, auth, ctx, caplog):
    # Paperless returns 404 for documents owned by another user without view permission.
    inst = make_instance(client, auth)
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1)
        with caplog.at_level("INFO", logger="paperdeck.sync"):
            assert hook(client, inst, inst["webhook_secret"], body={"doc_id": "99"}).status_code == 202
            assert wait_for(lambda: "document 99 is not visible" in caplog.text)
        time.sleep(0.3)
    assert _error_count(ctx) == 0
    assert _types(ctx) == []


def _error_count(ctx):
    from app.models import ErrorLog

    with ctx.scope() as db:
        return len(db.scalars(select(ErrorLog)).all())
