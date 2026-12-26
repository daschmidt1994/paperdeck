from datetime import UTC, datetime, timedelta

import httpx

from hosted_push import scheduler
from hosted_push.models import Installation, Reminder
from hosted_push.quiet import quiet_until


def item(key, fire_at: datetime, doc_id=None):
    return {"key": key, "fire_at": fire_at.isoformat().replace("+00:00", "Z"), "doc_id": doc_id}


async def setup(harness, **subscription):
    device = await harness.device("token-r")
    instance = await device.instance()
    await device.subscribe(instance, **subscription)
    url = f"/v1/instances/{instance['instance_id']}/reminders"

    async def sync(*items):
        return await device.request("PUT", url, json={"reminders": list(items)})

    async def listing():
        return {r["key"]: r for r in (await device.request("GET", url)).json()["reminders"]}

    return device, instance, sync, listing


async def test_sync_is_a_full_idempotent_reconciliation(harness):
    _, _, sync, listing = await setup(harness)
    now = harness.clock()
    a, b = item("a", now + timedelta(days=1), 5), item("b", now + timedelta(days=2))
    old = item("old", now - timedelta(minutes=6))
    assert (await sync(a, b, old)).json() == {"pending": 2}
    assert (await sync(a, b)).json() == {"pending": 2}
    moved = item("a", now + timedelta(days=3), 5)
    assert (await sync(moved)).json() == {"pending": 1}
    rows = await listing()
    assert list(rows) == ["a"] and rows["a"]["fire_at"] == "2026-06-04T12:00:00Z"


async def test_fires_once_and_keeps_fired_keys(harness):
    _, instance, sync, listing = await setup(harness)
    due = item("r1:doc9:2026-06-01", harness.clock() + timedelta(minutes=1), 9)
    await sync(due)
    assert await scheduler.fire_due_reminders(harness.ctx) == 0
    harness.clock.advance(minutes=2)
    assert await scheduler.fire_due_reminders(harness.ctx) == 1
    await scheduler.fire_due_reminders(harness.ctx)
    [message] = harness.google.messages
    assert message["data"]["type"] == "reminder"
    assert message["data"]["key"] == due["key"] and message["data"]["doc_id"] == "9"
    assert message["data"]["instance"] == instance["instance_id"]
    assert (await sync(due)).json() == {"pending": 0}
    assert (await listing())[due["key"]]["fired_at"]
    await sync()  # fired entries survive until the retention purge
    assert (await listing())[due["key"]]["fired_at"]


async def test_quiet_hours_postpone_and_survive_a_resync(harness):
    quiet = {"start": "13:00", "end": "17:00", "tz": "Europe/Vienna"}  # 11:00-15:00 UTC in June
    _, _, sync, _ = await setup(harness, quiet=quiet)
    due = item("q", harness.clock())
    await sync(due)
    await scheduler.fire_due_reminders(harness.ctx)
    assert harness.google.messages == []
    harness.clock.advance(hours=1)
    assert (await sync(due)).json() == {"pending": 1}
    harness.clock.advance(hours=2)
    await scheduler.fire_due_reminders(harness.ctx)
    assert len(harness.google.messages) == 1


def test_quiet_window_across_midnight_and_dst():
    night = datetime(2026, 6, 1, 21, 0, tzinfo=UTC)  # 23:00 in Vienna
    assert quiet_until(night, "22:00", "07:00", "Europe/Vienna") == datetime(2026, 6, 2, 5, 0, tzinfo=UTC)
    early = datetime(2026, 6, 2, 4, 0, tzinfo=UTC)
    assert quiet_until(early, "22:00", "07:00", "Europe/Vienna") == datetime(2026, 6, 2, 5, 0, tzinfo=UTC)
    assert quiet_until(datetime(2026, 6, 2, 5, 0, tzinfo=UTC), "22:00", "07:00", "Europe/Vienna") is None
    # clocks jump from 02:00 to 03:00 on 2027-03-28
    spring = datetime(2027, 3, 28, 0, 30, tzinfo=UTC)
    assert quiet_until(spring, "22:00", "07:00", "Europe/Vienna") == datetime(2027, 3, 28, 5, 0, tzinfo=UTC)


async def test_disabled_and_stale_reminders_are_not_sent(harness):
    device, instance, sync, listing = await setup(harness)
    await sync(item("x", harness.clock() + timedelta(minutes=1)))
    harness.clock.advance(hours=26)
    await scheduler.fire_due_reminders(harness.ctx)
    await device.subscribe(instance, enabled=False)
    await sync(item("y", harness.clock()))
    await scheduler.fire_due_reminders(harness.ctx)
    assert harness.google.messages == []
    assert all(r["fired_at"] for r in (await listing()).values())


async def test_temporary_failure_is_retried_later(harness):
    _, _, sync, listing = await setup(harness)
    await sync(item("x", harness.clock()))
    harness.google.fcm_responses = [httpx.Response(503) for _ in range(4)]
    await scheduler.fire_due_reminders(harness.ctx)
    assert len(harness.google.messages) == 4  # first try and three retries
    assert (await listing())["x"]["fired_at"] is None
    harness.clock.advance(minutes=6)
    await scheduler.fire_due_reminders(harness.ctx)
    assert (await listing())["x"]["fired_at"] is not None


async def test_gone_installation_keeps_reminders_pending(harness):
    device, _, sync, _ = await setup(harness)
    await sync(item("x", harness.clock()))
    with harness.ctx.sessions() as db:
        db.get(Installation, device.id).gone_at = harness.clock()
        db.commit()
    await scheduler.fire_due_reminders(harness.ctx)
    assert harness.google.messages == []
    with harness.ctx.sessions() as db:
        assert db.query(Reminder).one().fired_at is None


async def test_limits_and_validation(make_harness):
    h = await make_harness(max_pending_reminders=2)
    _, _, sync, listing = await setup(h)
    later = h.clock() + timedelta(days=1)
    over = await sync(item("a", later), item("b", later), item("c", later))
    assert over.status_code == 409 and over.json() == {"detail": "reminder_limit"}
    assert await listing() == {}
    for bad in (
        [item("a", later), item("a", later)],
        [item("with space", later)],
        [item("k" * 121, later)],
        [{"key": "a", "fire_at": "2027-01-01T00:00:00"}],
        [item("a", later, 0)],
        [{"key": "a", "fire_at": "0001-01-01T00:00:00+01:00"}],
    ):
        assert (await sync(*bad)).status_code == 422, bad
    big = await sync(*(item(f"{i}" + "k" * 100, later) for i in range(600)))
    assert big.status_code == 413
