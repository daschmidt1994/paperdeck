"""In-memory token buckets (single process) and client IP resolution behind trusted proxies."""

from __future__ import annotations

import ipaddress
import time
from collections import OrderedDict
from collections.abc import Callable, Sequence

from starlette.requests import Request

Network = ipaddress.IPv4Network | ipaddress.IPv6Network


class RateLimiter:
    def __init__(
        self,
        capacity: int,
        per_seconds: float,
        clock: Callable[[], float] = time.monotonic,
        max_keys: int = 50_000,
    ) -> None:
        self.capacity = capacity
        self.refill = capacity / per_seconds
        self._clock = clock
        self._max_keys = max_keys
        self._buckets: OrderedDict[str, tuple[float, float]] = OrderedDict()

    def _tokens(self, key: str, now: float) -> float:
        tokens, last = self._buckets.get(key, (float(self.capacity), now))
        return min(self.capacity, tokens + (now - last) * self.refill)

    def peek(self, key: str) -> float:
        """Seconds until a token is available (0 = available now); consumes nothing."""
        tokens = self._tokens(key, self._clock())
        return 0.0 if tokens >= 1 else (1 - tokens) / self.refill

    def check(self, key: str) -> float:
        """Consume one token. Returns 0 if allowed, else the seconds to wait."""
        now = self._clock()
        tokens = self._tokens(key, now)
        wait = 0.0 if tokens >= 1 else (1 - tokens) / self.refill
        self._buckets[key] = (tokens - 1 if tokens >= 1 else tokens, now)
        self._buckets.move_to_end(key)
        while len(self._buckets) > self._max_keys:
            self._buckets.popitem(last=False)
        return wait


def client_ip(request: Request, trusted: Sequence[Network]) -> str:
    """The peer address, or the rightmost untrusted X-Forwarded-For hop if the peer is a trusted proxy."""
    peer = request.client.host if request.client else "unknown"

    def parse(addr: str):
        try:
            return ipaddress.ip_address(addr)
        except ValueError:
            return None

    def is_trusted(addr: str) -> bool:
        ip = parse(addr)
        return ip is not None and any(ip in net for net in trusted)

    address = peer
    if is_trusted(peer):
        hops = [h.strip() for h in request.headers.get("x-forwarded-for", "").split(",") if h.strip()]
        for hop in reversed(hops):
            if parse(hop) is None:
                break
            address = hop
            if not is_trusted(hop):
                break
    ip = parse(address)
    if ip is not None and ip.version == 6:  # one subscriber usually owns a whole /64
        return str(ipaddress.ip_network(f"{address.split('%')[0]}/64", strict=False).network_address)
    return address
