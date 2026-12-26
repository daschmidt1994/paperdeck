"""FCM HTTP v1 data-only messages with retries, a concurrency cap and error classification."""

from __future__ import annotations

import asyncio
import enum
import logging
import random
from collections.abc import Awaitable, Callable

import httpx

from .google import GoogleAuthError, ServiceAccount

log = logging.getLogger(__name__)

SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
TTL = "86400s"
MAX_RETRIES = 3


class SendResult(enum.Enum):
    OK = "ok"
    GONE = "gone"  # the FCM token is dead: stop sending to this installation
    TEMPORARY = "temporary"  # still failing after retries
    FAILED = "failed"  # permanent error unrelated to the token


def is_dead_token(status_code: int, error: dict) -> bool:
    details = [d for d in error.get("details", []) if isinstance(d, dict)]
    codes = {error.get("status"), *(d.get("errorCode") for d in details)}
    if codes & {"UNREGISTERED", "NOT_FOUND"}:
        return True
    if status_code != 400 or "INVALID_ARGUMENT" not in codes:
        return False
    # INVALID_ARGUMENT also covers payload mistakes; only act when the token itself is named.
    fields = {v.get("field") for d in details for v in d.get("fieldViolations", [])}
    return "message.token" in fields or "registration token" in str(error.get("message", "")).lower()


class FCMClient:
    def __init__(
        self,
        account: ServiceAccount,
        http: httpx.AsyncClient,
        concurrency: int,
        sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
    ) -> None:
        self.account = account
        self.http = http
        self.url = f"https://fcm.googleapis.com/v1/projects/{account.project_id}/messages:send"
        self._slots = asyncio.Semaphore(concurrency)
        self._sleep = sleep

    async def send(self, token: str, data: dict[str, str]) -> SendResult:
        message = {"message": {"token": token, "data": data, "android": {"priority": "high", "ttl": TTL}}}
        for attempt in range(MAX_RETRIES + 1):
            retry_after = None
            try:
                async with self._slots:
                    bearer = await self.account.access_token(self.http)
                    response = await self.http.post(
                        self.url, json=message, headers={"Authorization": f"Bearer {bearer}"}
                    )
            except (httpx.HTTPError, GoogleAuthError) as exc:
                log.warning("FCM request failed: %s", type(exc).__name__)
            else:
                if response.status_code == 200:
                    return SendResult.OK
                if response.status_code == 401:
                    self.account.invalidate()
                elif response.status_code == 429 or response.status_code >= 500:
                    retry_after = response.headers.get("retry-after")
                else:
                    try:
                        error = response.json()["error"]
                        dead = is_dead_token(response.status_code, error)
                    except (ValueError, KeyError, TypeError, AttributeError):
                        dead = False
                    if dead:
                        return SendResult.GONE
                    log.error("FCM rejected a message: HTTP %d", response.status_code)
                    return SendResult.FAILED
                log.warning("FCM answered HTTP %d", response.status_code)
            if attempt < MAX_RETRIES:
                delay = 2**attempt + random.uniform(0, 0.5)  # noqa: S311 - jitter only
                if retry_after and retry_after.isdigit():
                    delay = max(delay, min(int(retry_after), 60))
                await self._sleep(delay)
        return SendResult.TEMPORARY
