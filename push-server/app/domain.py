"""Shared enums and small helpers (event types are shared with the Android app)."""

from __future__ import annotations

from datetime import UTC, datetime, time, timedelta
from enum import StrEnum
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError


class EventType(StrEnum):
    document_added = "document_added"
    document_inbox = "document_inbox"
    document_processed = "document_processed"
    document_failed = "document_failed"
    document_updated = "document_updated"
    document_deleted = "document_deleted"
    tag_added = "tag_added"
    tag_removed = "tag_removed"
    invoice_due = "invoice_due"
    invoice_overdue = "invoice_overdue"
    contract_expiring = "contract_expiring"
    notice_period = "notice_period"
    reminder = "reminder"
    inbox_stale = "inbox_stale"
    server_unreachable = "server_unreachable"
    server_reachable = "server_reachable"
    app_update = "app_update"
    push_server_error = "push_server_error"
    test = "test"


# Events a user can select in rules (the others are routed by the server itself).
RULE_EVENT_TYPES = [
    EventType.document_added,
    EventType.document_inbox,
    EventType.document_processed,
    EventType.document_failed,
    EventType.document_updated,
    EventType.document_deleted,
    EventType.tag_added,
    EventType.tag_removed,
    EventType.server_unreachable,
    EventType.server_reachable,
]

DATE_REMINDER_EVENT_TYPES = [
    EventType.invoice_due,
    EventType.invoice_overdue,
    EventType.contract_expiring,
    EventType.notice_period,
    EventType.reminder,
]

PRIORITIES = ["low", "default", "high", "urgent"]
PRIORITY_RANK = {name: i for i, name in enumerate(PRIORITIES)}
NTFY_PRIORITY = {"low": 2, "default": 3, "high": 4, "urgent": 5}
PRIVACY_LEVELS = ["hidden", "minimal", "full"]
TRANSPORTS = ["unifiedpush", "ntfy", "apns", "fcm"]
DEFAULT_RULE_EVENTS = [
    EventType.document_added,
    EventType.document_failed,
    EventType.server_unreachable,
    EventType.server_reachable,
]


def max_priority(a: str, b: str) -> str:
    return a if PRIORITY_RANK[a] >= PRIORITY_RANK[b] else b


def parse_hhmm(value: str) -> time:
    hh, mm = value.split(":")
    return time(int(hh), int(mm))


def valid_timezone(name: str) -> bool:
    try:
        ZoneInfo(name)
    except (ZoneInfoNotFoundError, ValueError):
        return False
    return True


def quiet_release_time(start: str | None, end: str | None, tz_name: str, now: datetime) -> datetime | None:
    """If ``now`` lies inside the quiet window return the UTC time the window ends, else ``None``."""
    if not start or not end or start == end:
        return None
    try:
        tz = ZoneInfo(tz_name)
    except (ZoneInfoNotFoundError, ValueError):
        tz = ZoneInfo("UTC")
    local = now.astimezone(tz)
    s, e = parse_hhmm(start), parse_hhmm(end)
    t = local.time().replace(second=0, microsecond=0)
    inside = (s <= t < e) if s < e else (t >= s or t < e)
    if not inside:
        return None
    end_local = datetime.combine(local.date(), e, tzinfo=tz)
    if end_local <= local:
        end_local += timedelta(days=1)
    return end_local.astimezone(UTC)
