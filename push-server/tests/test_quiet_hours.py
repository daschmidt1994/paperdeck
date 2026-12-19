from __future__ import annotations

from datetime import UTC, datetime

import pytest
from sqlalchemy import select

from app.domain import quiet_release_time
from app.events import emit_event
from app.models import Delivery, Instance
from tests.conftest import make_instance, make_up_device


def utc(*args) -> datetime:
    return datetime(*args, tzinfo=UTC)


@pytest.mark.parametrize(
    ("now", "expected"),
    [
        (utc(2026, 12, 19, 12, 0), None),
        (utc(2026, 12, 19, 21, 59), None),
        (utc(2026, 12, 19, 22, 0), utc(2026, 12, 20, 7, 0)),  # window start is inclusive
        (utc(2026, 12, 19, 23, 30), utc(2026, 12, 20, 7, 0)),  # crosses midnight
        (utc(2026, 12, 20, 3, 0), utc(2026, 12, 20, 7, 0)),
        (utc(2026, 12, 20, 7, 0), None),  # window end is exclusive
    ],
)
def test_overnight_window_utc(now, expected):
    assert quiet_release_time("22:00", "07:00", "UTC", now) == expected


def test_same_day_window_and_disabled_window():
    assert quiet_release_time("13:00", "14:00", "UTC", utc(2026, 12, 19, 13, 30)) == utc(2026, 12, 19, 14, 0)
    assert quiet_release_time("13:00", "14:00", "UTC", utc(2026, 12, 19, 14, 0)) is None
    assert quiet_release_time(None, None, "UTC", utc(2026, 12, 19, 13, 30)) is None
    assert quiet_release_time("08:00", "08:00", "UTC", utc(2026, 12, 19, 8, 0)) is None


def test_window_uses_device_time_zone_including_dst():
    # 2026-12-19 22:30 UTC is 23:30 in Vienna (CET, UTC+1); window ends 07:00 CET = 06:00 UTC
    assert quiet_release_time("22:00", "07:00", "Europe/Vienna", utc(2026, 12, 19, 22, 30)) == utc(
        2026, 12, 20, 6, 0
    )
    # in summer (CEST, UTC+2) 21:30 UTC is 23:30 local; ends 05:00 UTC
    assert quiet_release_time("22:00", "07:00", "Europe/Vienna", utc(2026, 7, 1, 21, 30)) == utc(
        2026, 7, 2, 5, 0
    )
    assert quiet_release_time("22:00", "07:00", "Europe/Vienna", utc(2026, 7, 1, 12, 0)) is None


def test_unknown_time_zone_falls_back_to_utc():
    assert quiet_release_time("22:00", "07:00", "Nowhere/Land", utc(2026, 12, 19, 23, 0)) == utc(
        2026, 12, 20, 7, 0
    )


def _hold_for(ctx, client, auth, push_keys, *, priority, bypass=False):
    from datetime import timedelta

    from app.db import utcnow

    now = utcnow()  # a window around "now" (may wrap midnight) so the test is independent of the clock
    now_window, end = (
        (now - timedelta(hours=1)).strftime("%H:%M"),
        (now + timedelta(hours=1)).strftime("%H:%M"),
    )
    inst_json = make_instance(client, auth)
    dev = make_up_device(client, auth, push_keys, quiet_start=now_window, quiet_end=end)
    with ctx.scope() as db:
        inst = db.get(Instance, inst_json["id"])
        event = emit_event(
            db,
            ctx,
            type="reminder",
            route="reminder",
            instance=inst,
            user_id=inst.owner_id,
            dedup_key=f"q:{priority}:{bypass}",
            priority=priority,
            bypass_quiet=bypass,
        )
        row = db.scalar(
            select(Delivery).where(Delivery.event_id == event.id, Delivery.device_id == dev["id"])
        )
        return row.next_attempt_at


def test_normal_priority_is_held_until_quiet_hours_end(client, auth, ctx, push_keys):
    held = _hold_for(ctx, client, auth, push_keys, priority="default")
    from app.db import utcnow

    assert held > utcnow()


def test_urgent_and_bypass_ignore_quiet_hours(client, auth, ctx, push_keys):
    from app.db import utcnow

    urgent = _hold_for(ctx, client, auth, push_keys, priority="urgent")
    assert urgent <= utcnow()


def test_rule_bypass_flag_ignores_quiet_hours(client, auth, ctx, push_keys):
    from app.db import utcnow

    held = _hold_for(ctx, client, auth, push_keys, priority="high", bypass=True)
    assert held <= utcnow()
