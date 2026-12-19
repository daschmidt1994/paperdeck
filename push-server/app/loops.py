"""Supervised background loops with heartbeats (used by /readyz)."""

from __future__ import annotations

import asyncio
import contextlib
import logging
import time
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from datetime import timedelta

import httpx
from sqlalchemy import delete

from .context import AppContext
from .db import utcnow
from .events import emit_event
from .models import Event, WebSession
from .paperless import describe_error
from .settings_store import get_setting, set_setting
from .sync import prune_snapshots

log = logging.getLogger("paperdeck.loops")


@dataclass
class LoopInfo:
    name: str
    interval: float
    stale_after: float
    task: asyncio.Task | None = None
    last_beat: float = field(default_factory=time.monotonic)

    def alive(self) -> bool:
        return (
            self.task is not None
            and not self.task.done()
            and time.monotonic() - self.last_beat < self.stale_after
        )


class Loops:
    def __init__(self, ctx: AppContext) -> None:
        self.ctx = ctx
        self.loops: dict[str, LoopInfo] = {}

    def start(
        self, name: str, interval: float, fn: Callable[[], Awaitable[None]], stale_after: float | None = None
    ) -> None:
        info = LoopInfo(name, interval, stale_after or max(interval * 5, 900))
        self.loops[name] = info
        info.task = asyncio.create_task(self._run(info, fn), name=f"loop-{name}")

    async def _run(self, info: LoopInfo, fn: Callable[[], Awaitable[None]]) -> None:
        while True:
            info.last_beat = time.monotonic()
            try:
                await fn()
            except asyncio.CancelledError:
                raise
            except Exception as exc:  # noqa: BLE001 - the loop must survive anything
                try:
                    log.error("loop %s failed: %s", info.name, describe_error(exc))
                    await asyncio.to_thread(self.ctx.report_error, info.name, f"{type(exc).__name__}: {exc}")
                except Exception:  # noqa: BLE001, S110 - even recording errors may fail (e.g. DB outage)
                    pass
            info.last_beat = time.monotonic()
            await asyncio.sleep(info.interval)

    def health(self) -> dict[str, bool]:
        return {name: info.alive() for name, info in self.loops.items()}

    async def stop(self) -> None:
        for info in self.loops.values():
            if info.task:
                info.task.cancel()
        for info in self.loops.values():
            if info.task:
                with contextlib.suppress(asyncio.CancelledError, Exception):
                    await info.task


def maintenance(ctx: AppContext) -> None:
    """Prune old snapshots, events (and their deliveries), expired sessions and error-log rows."""
    prune_snapshots(ctx)
    with ctx.scope() as db:
        db.execute(
            delete(Event).where(
                Event.created_at < utcnow() - timedelta(days=ctx.settings.event_retention_days)
            )
        )
        db.execute(delete(WebSession).where(WebSession.expires_at < utcnow()))
    ctx.prune_errors()


async def check_updates(ctx: AppContext) -> None:
    """Look for a new GitHub release of the app and notify (once per release)."""
    if not ctx.settings.update_check:
        return
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "Paperdeck-Push-Server"}
    if ctx.settings.update_token:
        headers["Authorization"] = f"Bearer {ctx.settings.update_token}"
    url = f"https://api.github.com/repos/{ctx.settings.update_repo}/releases/latest"
    async with httpx.AsyncClient(timeout=15.0) as http:
        resp = await http.get(url, headers=headers)
    if resp.status_code == 404:  # no release published yet (or repository not visible)
        return
    resp.raise_for_status()
    tag = str(resp.json().get("tag_name") or "")
    if not tag:
        return

    def record() -> None:
        with ctx.scope() as db:
            previous = get_setting(db, "last_seen_release")
            if previous == tag:
                return
            set_setting(db, "last_seen_release", tag)
            if previous is not None:  # first run only records the baseline instead of notifying
                emit_event(
                    db,
                    ctx,
                    type="app_update",
                    route="all",
                    dedup_key=f"app_update:{tag}",
                    payload={"release": tag[:50]},
                )

    await asyncio.to_thread(record)
