"""Reminder synchronisation: the app sends the full desired set per installation and instance."""

from __future__ import annotations

from datetime import UTC, timedelta

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select

from ..deps import Device, device, membership
from ..models import Reminder
from ..schemas import PendingOut, ReminderOut, RemindersIn, RemindersOut

router = APIRouter(prefix="/v1/instances", tags=["reminders"])

PAST_TOLERANCE = timedelta(minutes=5)


def _existing(dev: Device, instance_id: str) -> dict[str, Reminder]:
    rows = dev.db.scalars(
        select(Reminder).where(
            Reminder.installation_id == dev.installation.id, Reminder.instance_id == instance_id
        )
    )
    return {row.key: row for row in rows}


@router.put("/{instance_id}/reminders", response_model=PendingOut)
async def sync_reminders(instance_id: str, body: RemindersIn, dev: Device = Depends(device)) -> PendingOut:
    membership(dev, instance_id)
    cutoff = dev.ctx.now() - PAST_TOLERANCE
    existing = _existing(dev, instance_id)
    desired = {item.key: item for item in body.reminders}
    pending = 0
    for key, row in existing.items():
        if key not in desired and row.fired_at is None:
            dev.db.delete(row)
    for key, item in desired.items():
        fire_at = item.fire_at.astimezone(UTC)
        row = existing.get(key)
        if row is None:
            if fire_at < cutoff:
                continue
            dev.db.add(
                Reminder(
                    installation_id=dev.installation.id,
                    instance_id=instance_id,
                    key=key,
                    doc_id=item.doc_id,
                    fire_at=fire_at,
                    due_at=fire_at,
                )
            )
        elif row.fired_at is not None:
            continue
        else:
            row.doc_id = item.doc_id
            # A past time never replaces a pending one (it may be waiting for quiet hours to end).
            if fire_at != row.fire_at and fire_at >= cutoff:
                row.fire_at = row.due_at = fire_at
                row.attempts = 0
        pending += 1
    if pending > dev.ctx.settings.max_pending_reminders:
        dev.db.rollback()
        raise HTTPException(409, "reminder_limit")
    dev.db.commit()
    return PendingOut(pending=pending)


@router.get("/{instance_id}/reminders", response_model=RemindersOut)
async def list_reminders(instance_id: str, dev: Device = Depends(device)) -> RemindersOut:
    membership(dev, instance_id)
    rows = sorted(_existing(dev, instance_id).values(), key=lambda r: (r.fire_at, r.key))
    return RemindersOut(
        reminders=[
            ReminderOut(key=r.key, fire_at=r.fire_at, doc_id=r.doc_id, fired_at=r.fired_at) for r in rows
        ]
    )
