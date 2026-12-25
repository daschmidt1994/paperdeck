"""Aggregate counts only; no ids."""

from __future__ import annotations

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .models import Installation, Instance, Membership, Reminder


def collect(db: Session) -> dict[str, int]:
    def count(model, *where) -> int:
        return db.scalar(select(func.count()).select_from(model).where(*where))

    return {
        "installations": count(Installation),
        "installations_gone": count(Installation, Installation.gone_at.is_not(None)),
        "instances": count(Instance),
        "instances_blocked": count(Instance, Instance.blocked.is_(True)),
        "subscriptions": count(Membership, Membership.user_hash.is_not(None)),
        "reminders_pending": count(Reminder, Reminder.fired_at.is_(None)),
    }
