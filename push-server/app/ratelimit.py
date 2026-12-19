"""In-memory token bucket rate limiting and client IP resolution."""

from __future__ import annotations

import ipaddress
import time
from collections.abc import Callable

from fastapi import Request


class RateLimiter:
    def __init__(
        self, capacity: int, per_seconds: float, clock: Callable[[], float] = time.monotonic
    ) -> None:
        self.capacity = capacity
        self.refill = capacity / per_seconds
        self._clock = clock
        self._buckets: dict[str, tuple[float, float]] = {}

    def check(self, key: str) -> float:
        """Consume one token. Returns 0 if allowed, else the seconds until a token is available."""
        now = self._clock()
        tokens, last = self._buckets.get(key, (float(self.capacity), now))
        tokens = min(self.capacity, tokens + (now - last) * self.refill)
        if tokens >= 1:
            self._buckets[key] = (tokens - 1, now)
            result = 0.0
        else:
            self._buckets[key] = (tokens, now)
            result = (1 - tokens) / self.refill
        if len(self._buckets) > 10_000:
            self._buckets = {k: v for k, v in self._buckets.items() if v[0] < self.capacity}
        return result

    def reset(self, key: str) -> None:
        self._buckets.pop(key, None)


def client_ip(request: Request, trusted: list[ipaddress.IPv4Network | ipaddress.IPv6Network]) -> str:
    peer = request.client.host if request.client else "unknown"
    if not trusted:
        return peer

    def is_trusted(addr: str) -> bool:
        try:
            ip = ipaddress.ip_address(addr)
        except ValueError:
            return False
        return any(ip in net for net in trusted)

    if not is_trusted(peer):
        return peer
    forwarded = [p.strip() for p in request.headers.get("x-forwarded-for", "").split(",") if p.strip()]
    for addr in reversed(forwarded):  # rightmost untrusted hop is the real client
        if not is_trusted(addr):
            return addr
    return forwarded[0] if forwarded else peer


class Limiters:
    def __init__(self) -> None:
        self.login = RateLimiter(10, 300)
        self.webhook = RateLimiter(60, 60)
        self.token = RateLimiter(20, 300)
        self.api_auth_failures = RateLimiter(20, 300)
