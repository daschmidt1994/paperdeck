"""Application context shared by routes, background loops and the CLI."""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, field
from datetime import timedelta

from sqlalchemy import Engine, delete
from sqlalchemy.orm import Session, sessionmaker

from .apns import ApnsProvider
from .config import Settings
from .db import session_scope, utcnow
from .fcm import FCMProvider
from .ratelimit import Limiters
from .security import Crypto, sanitize

log = logging.getLogger("paperdeck.errors")


@dataclass
class AppContext:
    settings: Settings
    crypto: Crypto
    engine: Engine
    session_factory: sessionmaker[Session]
    limiters: Limiters = field(default_factory=Limiters)
    instance_locks: dict[str, asyncio.Lock] = field(default_factory=dict)
    etags: dict[str, str] = field(default_factory=dict)
    background: set[asyncio.Task] = field(default_factory=set)
    _error_events: dict[str, float] = field(default_factory=dict)

    apns: ApnsProvider | None = field(init=False, default=None)
    fcm: FCMProvider | None = field(init=False, default=None)

    def __post_init__(self):
        cfg = self.settings
        if (cfg.apns_key or cfg.apns_key_file) and cfg.apns_team_id and cfg.apns_key_id and cfg.apns_topic:
            try:
                self.apns = ApnsProvider(cfg)
            except Exception:
                log.error("Invalid APNs operator configuration, disabling APNs")
        if cfg.fcm_service_account_json or cfg.fcm_service_account_file:
            try:
                self.fcm = FCMProvider(cfg)
            except Exception:
                log.error("Invalid FCM operator configuration, disabling FCM")

    @property
    def transports(self) -> list[str]:
        names = ["unifiedpush", "ntfy"]
        if self.apns:
            names.append("apns")
        if self.fcm:
            names.append("fcm")
        return names

    def lock_for(self, instance_id: str) -> asyncio.Lock:
        return self.instance_locks.setdefault(instance_id, asyncio.Lock())

    def scope(self):
        return session_scope(self.session_factory)

    def report_error(self, component: str, message: str, *, notify: bool = True) -> None:
        """Record a sanitised error and (rate limited) notify admins. Never raises."""
        import time

        try:
            clean = sanitize(message, limit=580)
            log.error("%s: %s", component, clean)
            with self.scope() as db:
                from .models import ErrorLog

                db.add(ErrorLog(component=component[:50], message=clean))
            now = time.monotonic()
            if notify and now - self._error_events.get(component, -1e9) > 600:
                self._error_events[component] = now
                from .events import emit_event

                with self.scope() as db:
                    emit_event(
                        db,
                        self,
                        type="push_server_error",
                        route="admins",
                        dedup_key=f"push_server_error:{component}:{int(time.time() // 600)}",
                        payload={"component": component[:50]},
                    )
        except Exception:  # noqa: BLE001 - recording errors must never break the caller
            log.exception("failed to record error")

    def prune_errors(self, days: int = 30) -> None:
        from .models import ErrorLog

        with self.scope() as db:
            db.execute(delete(ErrorLog).where(ErrorLog.time < utcnow() - timedelta(days=days)))
