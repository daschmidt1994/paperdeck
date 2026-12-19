from __future__ import annotations

import respx
from sqlalchemy import select

from app.models import Delivery, DocSnapshot, Event, Instance, Rule
from app.sync import poll_instance
from tests.conftest import make_instance, make_up_device
from tests.fake_paperless import FakePaperless


def event_types(ctx) -> list[str]:
    with ctx.scope() as db:
        return [e.type for e in db.scalars(select(Event).order_by(Event.created_at, Event.id)).all()]


def setup_world(client, auth, ctx, push_keys):
    inst = make_instance(client, auth)
    make_up_device(client, auth, push_keys)
    with ctx.scope() as db:
        db.add(
            Rule(
                user_id=db.get(Instance, inst["id"]).owner_id,
                name="all",
                priority="high",
                event_types=[
                    "document_added",
                    "document_inbox",
                    "document_processed",
                    "document_failed",
                    "document_updated",
                    "document_deleted",
                    "tag_added",
                    "tag_removed",
                    "server_unreachable",
                    "server_reachable",
                ],
            )
        )
    return inst


async def test_baseline_then_new_changed_failed_deleted(client, auth, ctx, push_keys):
    inst = setup_world(client, auth, ctx, push_keys)
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1, [7])
        fake.add_doc(2, [])
        assert await poll_instance(ctx, inst["id"]) is True
        assert event_types(ctx) == []  # baseline never notifies about existing documents
        with ctx.scope() as db:
            assert db.get(DocSnapshot, (inst["id"], 1)).tags == [7]
            row = db.get(Instance, inst["id"])
            assert (
                row.state["last_seen_doc_id"] == 2
                and row.reachable is True
                and row.paperless_version == "3.6.2"
            )

        fake.add_doc(3, [5])  # new document in the inbox
        await poll_instance(ctx, inst["id"])
        assert event_types(ctx) == ["document_added", "document_inbox"]

        fake.edit_doc(1, tags=[7, 5])  # tag added
        fake.edit_doc(2, correspondent=12)  # other field
        await poll_instance(ctx, inst["id"])
        types = event_types(ctx)
        assert (
            types.count("tag_added") == 1
            and types.count("document_updated") == 1
            and types.count("document_inbox") == 2
        )

        fake.edit_doc(1, tags=[7])  # tag removed
        await poll_instance(ctx, inst["id"])
        assert event_types(ctx).count("tag_removed") == 1

        fake.add_task("failure")
        fake.add_task("success", [3])
        await poll_instance(ctx, inst["id"])
        types = event_types(ctx)
        assert types.count("document_failed") == 1 and types.count("document_processed") == 1

        fake.trash_doc(2)
        await poll_instance(ctx, inst["id"])
        assert event_types(ctx).count("document_deleted") == 1
        with ctx.scope() as db:
            assert db.get(DocSnapshot, (inst["id"], 2)) is None

        before = len(event_types(ctx))
        await poll_instance(ctx, inst["id"])  # nothing changed: no duplicates
        assert len(event_types(ctx)) == before


async def test_no_titles_or_content_stored(client, auth, ctx, push_keys):
    inst = setup_world(client, auth, ctx, push_keys)
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1, [])
        await poll_instance(ctx, inst["id"])
        fake.add_doc(2, [])
        await poll_instance(ctx, inst["id"])
    with ctx.scope() as db:
        dump = " ".join(str(e.payload) for e in db.scalars(select(Event)).all())
        snaps = " ".join(str(s.__dict__) for s in db.scalars(select(DocSnapshot)).all())
    assert "Secret title" not in dump + snaps


async def test_unreachable_and_recovery_events(client, auth, ctx, push_keys):
    inst = setup_world(client, auth, ctx, push_keys)
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1)
        await poll_instance(ctx, inst["id"])
        fake.down = True
        results = [await poll_instance(ctx, inst["id"]) for _ in range(5)]
        assert results == [False] * 5
        assert event_types(ctx) == ["server_unreachable"]  # once, after the 3rd consecutive failure
        with ctx.scope() as db:
            row = db.get(Instance, inst["id"])
            assert (
                row.reachable is False and "unreachable" not in (row.last_error or "") and row.fail_count == 5
            )
        fake.down = False
        assert await poll_instance(ctx, inst["id"]) is True
        assert event_types(ctx) == ["server_unreachable", "server_reachable"]
        fake.down = True
        for _ in range(3):
            await poll_instance(ctx, inst["id"])
        assert event_types(ctx).count("server_unreachable") == 2  # a new episode notifies again


async def test_auth_error_is_recorded_without_token(client, auth, ctx, push_keys):
    import httpx

    inst = setup_world(client, auth, ctx, push_keys)
    with respx.mock() as router:
        router.route(host="paperless.example.com").mock(
            return_value=httpx.Response(403, json={"detail": "no"})
        )
        assert await poll_instance(ctx, inst["id"]) is False
    with ctx.scope() as db:
        error = db.get(Instance, inst["id"]).last_error
    assert "rejected the API token" in error and "paperless-token-123" not in error


async def test_deliveries_follow_rules(client, auth, ctx, push_keys):
    inst = make_instance(client, auth)
    make_up_device(client, auth, push_keys)
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1)
        await poll_instance(ctx, inst["id"])
        fake.add_doc(2, [7])
        fake.edit_doc(1, tags=[7])
        await poll_instance(ctx, inst["id"])
    # default rule: document_added only (tag_added is not subscribed)
    assert event_types(ctx).count("document_added") == 1
    with ctx.scope() as db:
        deliveries = db.scalars(select(Delivery)).all()
        assert len(deliveries) == len([e for e in event_types(ctx) if e in ("document_added",)])
        assert all(d.status == "pending" for d in deliveries)
