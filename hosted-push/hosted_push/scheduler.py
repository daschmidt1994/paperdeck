"""Background loops: due reminders (every 30 s) and retention purge (hourly). One process only."""

from __future__ import annotations

import asyncio
import logging
from collections.abc import Awaitable, Callable
from datetime import timedelta

from sqlalchemy import delete, exists, or_, select, update

from .context import Context
from .delivery import deliver, payload
from .fcm import SendResult
from .models import Challenge, Event, Installation, Instance, Membership, Reminder
from .quiet import quiet_until

log = logging.getLogger(__name__)

REMINDER_INTERVAL = 30
PURGE_INTERVAL = 3600
BATCH = 200
MAX_ATTEMPTS = 6
RETRY_DELAY = timedelta(minutes=5)
STALE_AFTER = timedelta(hours=24)

UNSEEN_RETENTION = timedelta(days=90)
GONE_RETENTION = timedelta(days=30)
EVENT_RETENTION = timedelta(days=7)
FIRED_RETENTION = timedelta(days=7)
ORPHAN_RETENTION = timedelta(days=7)


async def fire_due_reminders(ctx: Context) -> int:
    """Send everything that is due. Returns the number of reminders handled."""
    total = 0
    while True:
        now = ctx.now()
        with ctx.sessions() as db:
            rows = db.execute(
                select(Reminder, Membership)
                .join(
                    Membership,
                    (Membership.installation_id == Reminder.installation_id)
                    & (Membership.instance_id == Reminder.instance_id),
                )
                .join(Installation, Installation.id == Reminder.installation_id)
                .join(Instance, Instance.id == Reminder.instance_id)
                .where(
                    Reminder.fired_at.is_(None),
                    Reminder.due_at <= now,
                    Installation.gone_at.is_(None),
                    Instance.blocked.is_(False),
                )
                .order_by(Reminder.due_at)
                .limit(BATCH)
            ).all()
            due: list[Reminder] = []
            for reminder, membership in rows:
                until = None
                if membership.quiet_start and membership.quiet_end and membership.quiet_tz:
                    until = quiet_until(
                        now, membership.quiet_start, membership.quiet_end, membership.quiet_tz
                    )
                if not membership.enabled or now - reminder.due_at > STALE_AFTER:
                    reminder.fired_at = now  # nothing to send any more
                elif until:
                    reminder.due_at = until
                else:
                    due.append(reminder)
            db.commit()
        results = await asyncio.gather(
            *(
                deliver(
                    ctx,
                    r.installation_id,
                    payload("reminder", r.instance_id, doc_id=r.doc_id, key=r.key),
                )
                for r in due
            ),
            return_exceptions=True,
        )
        with ctx.sessions() as db:
            for reminder, result in zip(due, results, strict=True):
                if result is SendResult.GONE:
                    continue  # stays pending; sent if a new token arrives in time
                values: dict = {"fired_at": ctx.now()}
                if isinstance(result, BaseException) or result is SendResult.TEMPORARY:
                    if isinstance(result, BaseException):
                        log.error("Reminder delivery failed: %s", type(result).__name__)
                    if reminder.attempts + 1 < MAX_ATTEMPTS:
                        values = {"due_at": ctx.now() + RETRY_DELAY, "attempts": reminder.attempts + 1}
                db.execute(
                    update(Reminder)
                    .where(
                        Reminder.installation_id == reminder.installation_id,
                        Reminder.instance_id == reminder.instance_id,
                        Reminder.key == reminder.key,
                        Reminder.fire_at == reminder.fire_at,  # not rescheduled meanwhile
                    )
                    .values(**values)
                )
            db.commit()
        total += len(rows)
        if len(rows) < BATCH:
            return total


def purge(ctx: Context) -> dict[str, int]:
    """Apply the retention rules of the API contract."""
    now = ctx.now()
    with ctx.sessions() as db:

        def run(statement) -> int:
            return db.execute(statement.execution_options(synchronize_session=False)).rowcount

        removed = {
            "installations": run(
                delete(Installation).where(
                    or_(
                        Installation.last_seen_at < now - UNSEEN_RETENTION,
                        Installation.gone_at < now - GONE_RETENTION,
                    )
                )
            ),
            "events": run(delete(Event).where(Event.created_at < now - EVENT_RETENTION)),
            "reminders": run(delete(Reminder).where(Reminder.fired_at < now - FIRED_RETENTION)),
            "challenges": run(delete(Challenge).where(Challenge.expires_at < now)),
        }
        has_member = exists().where(Membership.instance_id == Instance.id)
        run(update(Instance).where(has_member).values(orphaned_at=None))
        run(update(Instance).where(~has_member, Instance.orphaned_at.is_(None)).values(orphaned_at=now))
        removed["instances"] = run(
            delete(Instance).where(~has_member, Instance.orphaned_at < now - ORPHAN_RETENTION)
        )
        db.commit()
    return removed


async def _loop(name: str, interval: float, step: Callable[[], Awaitable[None]]) -> None:
    while True:
        try:
            await step()
        except asyncio.CancelledError:
            raise
        except Exception as exc:  # keep the loop alive
            log.error("%s loop failed: %s", name, type(exc).__name__)
        await asyncio.sleep(interval)


def start_loops(ctx: Context) -> list[asyncio.Task]:
    async def reminders() -> None:
        await fire_due_reminders(ctx)

    async def retention() -> None:
        removed = purge(ctx)
        if any(removed.values()):
            log.info("Purged %s", ", ".join(f"{k}={v}" for k, v in removed.items() if v))

    return [
        asyncio.create_task(_loop("reminder", REMINDER_INTERVAL, reminders)),
        asyncio.create_task(_loop("purge", PURGE_INTERVAL, retention)),
    ]
