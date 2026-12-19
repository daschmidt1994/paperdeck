"""Reminder scheduler. Documents are queried live from Paperless (``custom_field_query``), never mirrored."""

from __future__ import annotations

import asyncio
import json
import logging
from datetime import UTC, date, datetime, timedelta
from typing import Any
from zoneinfo import ZoneInfo

from sqlalchemy import select

from .conditions import DocFacts, evaluate
from .context import AppContext
from .db import utcnow
from .domain import DATE_REMINDER_EVENT_TYPES, parse_hhmm, valid_timezone
from .events import emit_event
from .models import Instance, Reminder
from .paperless import Connection, PaperlessClient, PaperlessError, describe_error

log = logging.getLogger("paperdeck.reminders")

CHECK_INTERVAL = timedelta(minutes=15)
DOC_FIELDS = "id,tags,correspondent,document_type,storage_path,custom_fields"
KINDS = ("custom_field_date", "inbox_age", "custom")


def validate_config(kind: str, config: dict[str, Any]) -> dict[str, Any]:
    """Validate/normalise a reminder config. Raises ``ValueError`` with a user-readable message."""
    cfg = dict(config)
    tz = cfg.setdefault("tz", "UTC")
    if not valid_timezone(tz):
        raise ValueError(f"unknown time zone: {tz}")
    if kind == "custom_field_date":
        cfg["field_id"] = int(cfg["field_id"])
        cfg["offset_days"] = int(cfg.get("offset_days", 0))
        if not 0 <= cfg["offset_days"] <= 3650:
            raise ValueError("offset_days must be between 0 and 3650")
        cfg["direction"] = cfg.get("direction", "before")
        if cfg["direction"] not in ("before", "after"):
            raise ValueError("direction must be 'before' or 'after'")
        default_event = "invoice_due" if cfg["direction"] == "before" else "invoice_overdue"
        cfg["event_type"] = cfg.get("event_type", default_event)
        if cfg["event_type"] not in DATE_REMINDER_EVENT_TYPES:
            raise ValueError("event_type must be one of " + ", ".join(DATE_REMINDER_EVENT_TYPES))
        cfg["lookback_days"] = int(cfg.get("lookback_days", 365))
        cfg["time"] = _hhmm(cfg.get("time", "08:00"))
    elif kind == "inbox_age":
        cfg["days"] = int(cfg["days"])
        if not 1 <= cfg["days"] <= 3650:
            raise ValueError("days must be between 1 and 3650")
        cfg["time"] = _hhmm(cfg.get("time", "08:00"))
        cfg["event_type"] = "inbox_stale"
    elif kind == "custom":
        has_at, rec = cfg.get("at"), cfg.get("recurrence")
        if bool(has_at) == bool(rec):
            raise ValueError("a custom reminder needs exactly one of 'at' or 'recurrence'")
        if has_at:
            cfg["at"] = _parse_local(has_at, tz).isoformat()
        else:
            if rec.get("freq") not in ("daily", "weekly", "monthly", "yearly"):
                raise ValueError("recurrence.freq must be daily, weekly, monthly or yearly")
            rec["time"] = _hhmm(rec.get("time", "08:00"))
            if rec["freq"] == "weekly" and not 0 <= int(rec.get("weekday", 0)) <= 6:
                raise ValueError("recurrence.weekday must be 0 (Monday) to 6 (Sunday)")
            if rec["freq"] in ("monthly", "yearly") and not 1 <= int(rec.get("day", 1)) <= 31:
                raise ValueError("recurrence.day must be 1-31")
            if rec["freq"] == "yearly" and not 1 <= int(rec.get("month", 1)) <= 12:
                raise ValueError("recurrence.month must be 1-12")
        if cfg.get("doc_id") is not None:
            cfg["doc_id"] = int(cfg["doc_id"])
        cfg["event_type"] = "reminder"
    else:
        raise ValueError(f"unknown reminder kind: {kind}")
    return cfg


def _hhmm(value: str) -> str:
    t = parse_hhmm(value)
    return f"{t.hour:02d}:{t.minute:02d}"


def _parse_local(value: str, tz: str) -> datetime:
    dt = datetime.fromisoformat(value)
    return dt if dt.tzinfo else dt.replace(tzinfo=ZoneInfo(tz))


def _clamp_day(year: int, month: int, day: int) -> date:
    import calendar

    return date(year, month, min(day, calendar.monthrange(year, month)[1]))


def next_custom_run(config: dict[str, Any], after: datetime) -> datetime | None:
    """Next fire time (UTC) strictly after ``after`` for a ``custom`` reminder; ``None`` if finished."""
    tz = ZoneInfo(config.get("tz", "UTC"))
    if config.get("at"):
        at = _parse_local(config["at"], config.get("tz", "UTC")).astimezone(UTC)
        return at if at > after else None
    rec = config["recurrence"]
    at_time = parse_hhmm(rec.get("time", "08:00"))
    local = after.astimezone(tz)
    freq = rec["freq"]
    for i in range(0, 800):
        if freq == "daily":
            day = local.date() + timedelta(days=i)
        elif freq == "weekly":
            day = local.date() + timedelta(days=i)
            if day.weekday() != int(rec.get("weekday", 0)):
                continue
        elif freq == "monthly":
            y, m = local.year + (local.month - 1 + i) // 12, (local.month - 1 + i) % 12 + 1
            day = _clamp_day(y, m, int(rec.get("day", 1)))
        else:
            day = _clamp_day(local.year + i, int(rec.get("month", 1)), int(rec.get("day", 1)))
        candidate = datetime.combine(day, at_time, tzinfo=tz).astimezone(UTC)
        if candidate > after:
            return candidate
    return None


def initial_next_run(kind: str, config: dict[str, Any], now: datetime | None = None) -> datetime | None:
    now = now or utcnow()
    return next_custom_run(config, now) if kind == "custom" else now


def _local_gate(config: dict[str, Any], now: datetime) -> datetime | None:
    """If it is before the configured time of day (local), return when to look again."""
    tz = ZoneInfo(config.get("tz", "UTC"))
    local = now.astimezone(tz)
    at = parse_hhmm(config.get("time", "08:00"))
    if local.time() < at:
        return datetime.combine(local.date(), at, tzinfo=tz).astimezone(UTC)
    return None


def _bucket(reminder: Reminder, now: datetime) -> str:
    if not reminder.repeat_hours:
        return "once"
    return str(int(now.timestamp() // (reminder.repeat_hours * 3600)))


def _load_due(ctx: AppContext) -> list[str]:
    with ctx.scope() as db:
        now = utcnow()
        rows = db.scalars(
            select(Reminder.id).where(
                Reminder.enabled.is_(True), Reminder.next_run_at.is_not(None), Reminder.next_run_at <= now
            )
        ).all()
        return list(rows)


def _emit(
    ctx: AppContext, reminder_id: str, event_type: str, doc_id: int | None, key: str, facts: DocFacts
) -> bool:
    with ctx.scope() as db:
        rem = db.get(Reminder, reminder_id)
        inst = db.get(Instance, rem.instance_id) if rem else None
        if rem is None or inst is None:
            return False
        event = emit_event(
            db,
            ctx,
            type=event_type,
            route="reminder",
            instance=inst,
            doc_id=doc_id,
            dedup_key=key,
            payload={"reminder_id": rem.id},
            facts=facts,
            user_id=rem.user_id,
            priority=rem.priority,
        )
        if event is not None:
            rem.last_fired_at = utcnow()
        return event is not None


def _finish(ctx: AppContext, reminder_id: str, next_run: datetime | None, error: str | None) -> None:
    with ctx.scope() as db:
        rem = db.get(Reminder, reminder_id)
        if rem is not None:
            rem.next_run_at, rem.last_error = next_run, error


async def _field_name(client: PaperlessClient, field_id: int) -> str:
    data = await client.json(f"/api/custom_fields/{field_id}/")
    if data.get("data_type") != "date":
        raise PaperlessError(f"custom field '{data.get('name')}' is not a date field")
    return data["name"]


async def _query_documents(client: PaperlessClient, params: dict[str, Any]) -> list[dict[str, Any]]:
    docs: list[dict[str, Any]] = []
    async for page in client.pages(
        "/api/documents/", {**params, "fields": DOC_FIELDS}, page_size=100, max_pages=10
    ):
        docs.extend(page)
    return docs


async def run_reminder(ctx: AppContext, reminder_id: str) -> None:
    def load() -> tuple[Reminder, Connection] | None:
        with ctx.scope() as db:
            rem = db.get(Reminder, reminder_id)
            inst = db.get(Instance, rem.instance_id) if rem else None
            if rem is None or inst is None or not rem.enabled:
                return None
            return rem, Connection.from_instance(inst, ctx.crypto)

    loaded = await asyncio.to_thread(load)
    if loaded is None:
        return
    rem, conn = loaded
    now = utcnow()
    cfg = rem.config
    tz = ZoneInfo(cfg.get("tz", "UTC"))

    if rem.kind == "custom":
        due = rem.next_run_at
        assert due is not None
        await asyncio.to_thread(
            _emit, ctx, rem.id, "reminder", cfg.get("doc_id"), f"rem:{rem.id}:{due.isoformat()}", DocFacts()
        )
        await asyncio.to_thread(_finish, ctx, rem.id, next_custom_run(cfg, max(now, due)), None)
        return

    gate = _local_gate(cfg, now)
    if gate is not None:
        await asyncio.to_thread(_finish, ctx, rem.id, gate, None)
        return
    try:
        async with PaperlessClient(conn) as client:
            if rem.kind == "custom_field_date":
                name = await _field_name(client, cfg["field_id"])
                today = now.astimezone(tz).date()
                if cfg["direction"] == "before":
                    lo, hi = today, today + timedelta(days=cfg["offset_days"])
                else:
                    hi = today - timedelta(days=cfg["offset_days"] + 1)
                    lo = today - timedelta(days=cfg["lookback_days"])
                query = json.dumps([name, "range", [lo.isoformat(), hi.isoformat()]])
                docs = await _query_documents(client, {"custom_field_query": query, "ordering": "id"})
            else:
                cutoff = now - timedelta(days=cfg["days"])
                docs = await _query_documents(
                    client, {"is_in_inbox": "true", "added__lt": cutoff.isoformat(), "ordering": "id"}
                )
    except PaperlessError as exc:
        await asyncio.to_thread(_finish, ctx, rem.id, now + CHECK_INTERVAL, describe_error(exc))
        return

    bucket = _bucket(rem, now)
    for doc in docs:
        facts = DocFacts.from_document(doc)
        if not evaluate(rem.conditions, facts):
            continue
        if rem.kind == "custom_field_date":
            value = facts.custom_fields.get(cfg["field_id"])
            key = f"rem:{rem.id}:{doc['id']}:{value}:{bucket}"
        else:
            key = f"rem:{rem.id}:{doc['id']}:{bucket}"
        await asyncio.to_thread(_emit, ctx, rem.id, cfg["event_type"], int(doc["id"]), key, facts)
    await asyncio.to_thread(_finish, ctx, rem.id, now + CHECK_INTERVAL, None)


async def scheduler_tick(ctx: AppContext) -> None:
    for reminder_id in await asyncio.to_thread(_load_due, ctx):
        try:
            await asyncio.wait_for(run_reminder(ctx, reminder_id), timeout=300)
        except Exception as exc:  # noqa: BLE001
            ctx.report_error("scheduler", f"reminder run failed: {describe_error(exc)}")
            await asyncio.to_thread(_finish, ctx, reminder_id, utcnow() + CHECK_INTERVAL, describe_error(exc))
