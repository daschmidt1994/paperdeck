"""Everything a request handler or background loop needs, built once per application."""

from __future__ import annotations

import asyncio
import logging
from collections import Counter
from collections.abc import Callable, Coroutine
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

from sqlalchemy.orm import Session, sessionmaker

from .config import Settings
from .crypto import TokenCipher
from .fcm import FCMClient
from .integrity import PlayIntegrity
from .ratelimit import RateLimiter

log = logging.getLogger(__name__)


def utcnow() -> datetime:
    return datetime.now(UTC)


class Limiters:
    def __init__(self, settings: Settings) -> None:
        self.auth_failures = RateLimiter(settings.auth_failures_per_minute, 60)
        self.webhook = RateLimiter(settings.webhook_rate_per_minute, 60)
        self.challenge = RateLimiter(settings.registrations_per_hour, 3600)
        self.register = RateLimiter(settings.registrations_per_hour, 3600)
        self.instance_create = RateLimiter(settings.instance_creates_per_hour, 3600)
        self.api = RateLimiter(settings.api_rate_per_minute, 60)
        self.test_push = RateLimiter(settings.test_pushes_per_minute, 60)


@dataclass
class Context:
    settings: Settings
    sessions: sessionmaker[Session]
    cipher: TokenCipher
    fcm: FCMClient
    integrity: PlayIntegrity | None
    limiters: Limiters
    now: Callable[[], datetime] = utcnow
    counters: Counter = field(default_factory=Counter)
    tasks: set[asyncio.Task] = field(default_factory=set)

    def spawn(self, coroutine: Coroutine[Any, Any, Any]) -> None:
        """Run a delivery after the response; keeps a reference until it is done."""
        task = asyncio.create_task(coroutine)
        self.tasks.add(task)
        task.add_done_callback(self._finished)

    def _finished(self, task: asyncio.Task) -> None:
        self.tasks.discard(task)
        if not task.cancelled() and task.exception() is not None:
            log.error("Background delivery failed: %s", type(task.exception()).__name__)

    async def drain(self, timeout: float = 30) -> None:
        if self.tasks:
            await asyncio.wait(set(self.tasks), timeout=timeout)
