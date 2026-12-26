"""Event creation, deduplication and fan-out to devices (rules, reminders, system events)."""

from __future__ import annotations

import logging
from typing import TYPE_CHECKING, Any

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .conditions import DocFacts, evaluate
from .db import utcnow
from .domain import PRIORITY_RANK, quiet_release_time
from .models import Delivery, Device, Event, Instance, Rule, User

if TYPE_CHECKING:
    from .context import AppContext

log = logging.getLogger("paperdeck.events")


def _eligible(device: Device, instance: Instance | None) -> bool:
    if not device.enabled:
        return False
    if device.endpoint_gone:
        return False
    return not (instance is not None and device.instance_ids and instance.id not in device.instance_ids)


def _devices_for_user(db: Session, user_id: str, instance: Instance | None) -> list[Device]:
    devices = db.scalars(select(Device).where(Device.user_id == user_id)).all()
    return [d for d in devices if _eligible(d, instance)]


def emit_event(
    db: Session,
    ctx: AppContext,
    *,
    type: str,
    dedup_key: str,
    route: str = "rules",
    instance: Instance | None = None,
    doc_id: int | None = None,
    payload: dict[str, Any] | None = None,
    facts: DocFacts | None = None,
    device: Device | None = None,
    user_id: str | None = None,
    priority: str = "default",
    channel_id: str | None = None,
    bypass_quiet: bool = False,
    match_types: set[str] | None = None,
) -> Event | None:
    """Create an event (``None`` if ``dedup_key`` was seen before) and its deliveries.

    ``route``: ``rules`` (owner's rules decide), ``reminder`` (owner's devices, given priority),
    ``device`` (exactly one device), ``admins`` (devices of all admins) or ``all`` (every device).

    ``match_types``: event types a rule may subscribe to in order to match (default: only ``type``).
    """
    if db.scalar(select(Event.id).where(Event.dedup_key == dedup_key)):
        return None
    event = Event(
        instance_id=instance.id if instance else None,
        type=type,
        doc_id=doc_id,
        dedup_key=dedup_key,
        payload=payload or {},
    )
    try:
        with db.begin_nested():
            db.add(event)
            db.flush()
    except IntegrityError:
        return None

    # (device, priority, rule_id, channel, bypass)
    targets: list[tuple[Device, str, str | None, str | None, bool]] = []
    if route == "rules" and instance is not None:
        rules = db.scalars(
            select(Rule).where(
                Rule.user_id == instance.owner_id,
                Rule.enabled.is_(True),
                (Rule.instance_id.is_(None)) | (Rule.instance_id == instance.id),
            )
        ).all()
        wanted = match_types or {type}
        matching = [
            r
            for r in rules
            if wanted.intersection(r.event_types) and evaluate(r.conditions, facts or DocFacts())
        ]
        if matching:
            best = max(matching, key=lambda r: PRIORITY_RANK[r.priority])
            bypass = any(r.bypass_quiet_hours for r in matching)
            channel = next((r.channel_id for r in matching if r.channel_id), None)
            targets = [
                (d, best.priority, best.id, channel, bypass)
                for d in _devices_for_user(db, instance.owner_id, instance)
            ]
    elif route == "reminder" and user_id:
        targets = [
            (d, priority, None, channel_id, bypass_quiet) for d in _devices_for_user(db, user_id, instance)
        ]
    elif route == "device" and device is not None:
        targets = [(device, priority, None, None, True)]
    elif route in ("admins", "all"):
        query = select(Device)
        if route == "admins":
            query = query.join(User, User.id == Device.user_id).where(User.is_admin.is_(True))
        targets = [(d, priority, None, None, False) for d in db.scalars(query).all() if _eligible(d, None)]

    now = utcnow()
    for dev, prio, rule_id, channel, bypass in targets:
        hold = None
        if not bypass and prio != "urgent":
            hold = quiet_release_time(dev.quiet_start, dev.quiet_end, dev.quiet_tz, now)
        db.add(
            Delivery(
                event_id=event.id,
                device_id=dev.id,
                rule_id=rule_id,
                priority=prio,
                channel_id=channel,
                status="pending",
                next_attempt_at=hold or now,
            )
        )
    db.flush()
    log.info("event %s type=%s deliveries=%d", event.id, type, len(targets))
    return event
