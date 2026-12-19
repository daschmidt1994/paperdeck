from __future__ import annotations

from datetime import UTC, datetime, timedelta

import pytest
import respx
from sqlalchemy import select

from app.db import utcnow
from app.models import Event, Reminder
from app.reminders import initial_next_run, next_custom_run, scheduler_tick, validate_config
from tests.conftest import make_instance, make_up_device
from tests.fake_paperless import FakePaperless


def events(ctx) -> list[Event]:
    with ctx.scope() as db:
        rows = db.scalars(select(Event).order_by(Event.created_at, Event.id)).all()
        for r in rows:
            db.expunge(r)
        return list(rows)


def make_reminder(client, auth, inst, kind, config, **extra) -> dict:
    body = {"name": "r", "instance_id": inst["id"], "kind": kind, "config": config, **extra}
    resp = client.post("/api/v1/reminders", json=body, headers=auth)
    assert resp.status_code == 201, resp.text
    return resp.json()


def make_due(ctx, reminder_id: str) -> None:
    with ctx.scope() as db:
        db.get(Reminder, reminder_id).next_run_at = utcnow() - timedelta(seconds=1)


def test_one_off_reminder_runs_once_in_future():
    after = datetime(2026, 12, 19, 8, 0, tzinfo=UTC)
    cfg = {"at": "2026-12-20T09:00:00", "tz": "Europe/Vienna"}
    assert next_custom_run(cfg, after) == datetime(2026, 12, 20, 8, 0, tzinfo=UTC)
    assert next_custom_run(cfg, datetime(2026, 12, 20, 8, 0, tzinfo=UTC)) is None


@pytest.mark.parametrize(
    ("rec", "after", "expected"),
    [
        ({"freq": "daily", "time": "08:00"}, datetime(2026, 12, 19, 9, 0, tzinfo=UTC), (2026, 12, 20)),
        ({"freq": "daily", "time": "08:00"}, datetime(2026, 12, 19, 7, 0, tzinfo=UTC), (2026, 12, 19)),
        (
            {"freq": "weekly", "weekday": 0, "time": "08:00"},
            datetime(2026, 12, 19, 7, 0, tzinfo=UTC),
            (2026, 12, 21),
        ),
        (
            {"freq": "monthly", "day": 31, "time": "08:00"},
            datetime(2027, 1, 31, 9, 0, tzinfo=UTC),
            (2027, 2, 28),
        ),
        (
            {"freq": "yearly", "month": 2, "day": 29, "time": "08:00"},
            datetime(2027, 3, 1, 0, 0, tzinfo=UTC),
            (2028, 2, 29),
        ),
    ],
)
def test_recurrence_next_run(rec, after, expected):
    nxt = next_custom_run({"tz": "UTC", "recurrence": rec}, after)
    assert nxt is not None and (nxt.year, nxt.month, nxt.day) == expected and nxt.hour == 8


def test_recurrence_respects_time_zone_and_dst():
    rec = {"tz": "Europe/Vienna", "recurrence": {"freq": "daily", "time": "08:00"}}
    winter = next_custom_run(rec, datetime(2026, 1, 10, 12, 0, tzinfo=UTC))
    summer = next_custom_run(rec, datetime(2026, 7, 10, 12, 0, tzinfo=UTC))
    assert winter.hour == 7 and summer.hour == 6  # 08:00 local = 07:00 / 06:00 UTC


def test_validate_config_rejects_bad_input():
    for kind, cfg in [
        ("custom_field_date", {"field_id": 1, "offset_days": -1}),
        ("custom_field_date", {"field_id": 1, "tz": "Mars/Base"}),
        ("inbox_age", {"days": 0}),
        ("custom", {}),
        ("custom", {"at": "2030-01-01T10:00:00", "recurrence": {"freq": "daily"}}),
        ("custom", {"recurrence": {"freq": "hourly"}}),
        ("nonsense", {}),
    ]:
        with pytest.raises(ValueError):
            validate_config(kind, cfg)
    assert initial_next_run("inbox_age", {"days": 3}) is not None


def world(client, auth, ctx, push_keys):
    inst = make_instance(client, auth)
    make_up_device(client, auth, push_keys)
    return inst


async def test_custom_field_date_reminder_fires_once_per_value(client, auth, ctx, push_keys):
    inst = world(client, auth, ctx, push_keys)
    rem = make_reminder(
        client, auth, inst, "custom_field_date",
        {"field_id": 4, "offset_days": 3, "direction": "before", "time": "00:00", "tz": "UTC"},
    )  # fmt: skip
    today = utcnow().date()
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1, [7], custom_fields=[{"field": 4, "value": (today + timedelta(days=2)).isoformat()}])
        fake.add_doc(2, [7], custom_fields=[{"field": 4, "value": (today + timedelta(days=30)).isoformat()}])
        fake.add_doc(3, [7], custom_fields=[{"field": 4, "value": (today - timedelta(days=1)).isoformat()}])
        make_due(ctx, rem["id"])
        await scheduler_tick(ctx)
        evs = events(ctx)
        assert [(e.type, e.doc_id) for e in evs] == [("invoice_due", 1)]
        assert all("Secret title" not in str(e.payload) for e in evs)

        make_due(ctx, rem["id"])  # run again the same day: dedup, nothing new
        await scheduler_tick(ctx)
        assert len(events(ctx)) == 1

        fake.edit_doc(1, custom_fields=[{"field": 4, "value": (today + timedelta(days=1)).isoformat()}])
        make_due(ctx, rem["id"])  # due date changed: a new notification is legitimate
        await scheduler_tick(ctx)
        assert len(events(ctx)) == 2
    with ctx.scope() as db:
        r = db.get(Reminder, rem["id"])
        assert r.last_error is None and r.next_run_at > utcnow() and r.last_fired_at is not None


async def test_overdue_reminder_uses_after_direction(client, auth, ctx, push_keys):
    inst = world(client, auth, ctx, push_keys)
    rem = make_reminder(
        client, auth, inst, "custom_field_date",
        {"field_id": 4, "offset_days": 0, "direction": "after", "time": "00:00"},
    )  # fmt: skip
    today = utcnow().date()
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1, [], custom_fields=[{"field": 4, "value": (today - timedelta(days=2)).isoformat()}])
        fake.add_doc(2, [], custom_fields=[{"field": 4, "value": today.isoformat()}])
        make_due(ctx, rem["id"])
        await scheduler_tick(ctx)
    assert [(e.type, e.doc_id) for e in events(ctx)] == [("invoice_overdue", 1)]


async def test_repeat_hours_renotifies_open_items(client, auth, ctx, push_keys):
    inst = world(client, auth, ctx, push_keys)
    rem = make_reminder(
        client, auth, inst, "custom_field_date",
        {"field_id": 4, "offset_days": 5, "time": "00:00"}, repeat_hours=1,
    )  # fmt: skip
    today = utcnow().date()
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.add_doc(1, [], custom_fields=[{"field": 4, "value": today.isoformat()}])
        make_due(ctx, rem["id"])
        await scheduler_tick(ctx)
        assert len(events(ctx)) == 1
        # Move the single dedup row into a previous hour bucket so the next run lands in a new bucket.
        with ctx.scope() as db:
            ev = db.scalars(select(Event)).one()
            ev.dedup_key = ev.dedup_key.rsplit(":", 1)[0] + ":0"
        make_due(ctx, rem["id"])
        await scheduler_tick(ctx)
    assert len(events(ctx)) == 2


async def test_inbox_age_reminder(client, auth, ctx, push_keys):
    inst = world(client, auth, ctx, push_keys)
    rem = make_reminder(client, auth, inst, "inbox_age", {"days": 3, "time": "00:00"})
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        old = fake.add_doc(1, [5])
        old["added"] = (utcnow() - timedelta(days=10)).isoformat()
        fresh = fake.add_doc(2, [5])
        fresh["added"] = utcnow().isoformat()
        other = fake.add_doc(3, [7])
        other["added"] = (utcnow() - timedelta(days=10)).isoformat()
        make_due(ctx, rem["id"])
        await scheduler_tick(ctx)
    assert [(e.type, e.doc_id) for e in events(ctx)] == [("inbox_stale", 1)]


async def test_custom_one_off_fires_and_finishes(client, auth, ctx, push_keys):
    inst = world(client, auth, ctx, push_keys)
    at = (utcnow() + timedelta(hours=1)).replace(tzinfo=None).isoformat(timespec="seconds")
    rem = make_reminder(client, auth, inst, "custom", {"at": at, "tz": "UTC", "doc_id": 42})
    await scheduler_tick(ctx)  # not due yet
    assert events(ctx) == []
    with ctx.scope() as db:
        row = db.get(Reminder, rem["id"])
        past = utcnow() - timedelta(seconds=1)
        row.config = {**row.config, "at": past.replace(tzinfo=None).isoformat(timespec="seconds")}
        row.next_run_at = past  # simulate the time having come
    await scheduler_tick(ctx)
    assert [(e.type, e.doc_id) for e in events(ctx)] == [("reminder", 42)]
    with ctx.scope() as db:
        assert db.get(Reminder, rem["id"]).next_run_at is None  # one-off: finished
    await scheduler_tick(ctx)
    assert len(events(ctx)) == 1


async def test_paperless_outage_records_error_and_retries_later(client, auth, ctx, push_keys):
    inst = world(client, auth, ctx, push_keys)
    rem = make_reminder(client, auth, inst, "inbox_age", {"days": 3, "time": "00:00"})
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.down = True
        make_due(ctx, rem["id"])
        await scheduler_tick(ctx)
    with ctx.scope() as db:
        r = db.get(Reminder, rem["id"])
        assert r.last_error and r.next_run_at > utcnow()
    assert events(ctx) == []


async def test_disabled_reminder_is_not_run(client, auth, ctx, push_keys):
    inst = world(client, auth, ctx, push_keys)
    rem = make_reminder(client, auth, inst, "inbox_age", {"days": 3, "time": "00:00"}, enabled=False)
    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        make_due(ctx, rem["id"])
        await scheduler_tick(ctx)
        assert fake.requests == []
