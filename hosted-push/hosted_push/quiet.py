"""Quiet hours: a daily window in the subscriber's time zone, possibly crossing midnight."""

from __future__ import annotations

from datetime import UTC, datetime, time, timedelta
from zoneinfo import ZoneInfo


def quiet_until(now: datetime, start: str, end: str, tz: str) -> datetime | None:
    """The UTC end of the quiet window containing ``now``, or None outside of it."""
    zone = ZoneInfo(tz)
    local = now.astimezone(zone)
    begin, finish, current = time.fromisoformat(start), time.fromisoformat(end), local.time()
    if begin < finish:
        inside, day = begin <= current < finish, local.date()
    else:
        inside = current >= begin or current < finish
        day = local.date() + timedelta(days=1) if current >= begin else local.date()
    if not inside:
        return None
    until = datetime.combine(day, finish, zone).astimezone(UTC)
    # Around a DST change the wall-clock end can map to an instant that is not in the future.
    return until if until > now else now + timedelta(minutes=15)
