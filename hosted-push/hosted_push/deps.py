"""Request dependencies: context, client address, rate limits and device authentication."""

from __future__ import annotations

import math
from collections.abc import Iterator
from dataclasses import dataclass
from datetime import timedelta

from fastapi import Depends, HTTPException, Request
from sqlalchemy.orm import Session

from .context import Context
from .crypto import hash_secret, secret_matches
from .models import Installation, Instance, Membership
from .ratelimit import RateLimiter, client_ip

LAST_SEEN_THROTTLE = timedelta(hours=1)
_DUMMY_HASH = hash_secret("no such row")


def context(request: Request) -> Context:
    return request.app.state.ctx


# Database dependencies and handlers are all `async def`: they run on the event loop one at a time between
# awaits, so check-then-write sequences (limits, deduplication) cannot race within the single worker.
async def database(ctx: Context = Depends(context)) -> Iterator[Session]:
    with ctx.sessions() as session:
        yield session


def too_many(wait: float) -> HTTPException:
    return HTTPException(429, "rate_limited", headers={"Retry-After": str(max(1, math.ceil(wait)))})


def limit(limiter: RateLimiter, key: str) -> None:
    wait = limiter.check(key)
    if wait:
        raise too_many(wait)


def address(request: Request, ctx: Context) -> str:
    return client_ip(request, ctx.settings.proxy_networks)


def check_auth_budget(request: Request, ctx: Context) -> str:
    """Refuse clients that used up their failed-authentication budget."""
    ip = address(request, ctx)
    wait = ctx.limiters.auth_failures.peek(ip)
    if wait:
        raise too_many(wait)
    return ip


def auth_failed(ctx: Context, ip: str) -> HTTPException:
    ctx.limiters.auth_failures.check(ip)
    ctx.counters["auth_failed"] += 1
    return HTTPException(401, "unauthorized", headers={"WWW-Authenticate": "Bearer"})


def verify_instance_secret(db: Session, instance_id: str, secret: str) -> Instance | None:
    """Same work and same answer for an unknown instance and a wrong secret."""
    instance = db.get(Instance, instance_id)
    valid = secret_matches(secret, instance.webhook_secret_hash if instance else _DUMMY_HASH)
    return instance if valid else None


@dataclass
class Device:
    installation: Installation
    db: Session
    ctx: Context


async def device(
    request: Request, ctx: Context = Depends(context), db: Session = Depends(database)
) -> Device:
    ip = check_auth_budget(request, ctx)
    scheme, _, credential = request.headers.get("authorization", "").partition(" ")
    installation_id, _, secret = credential.partition(".")
    installation = db.get(Installation, installation_id) if len(installation_id) == 36 else None
    valid = secret_matches(secret, installation.secret_hash if installation else _DUMMY_HASH)
    if scheme.lower() != "bearer" or installation is None or not valid:
        raise auth_failed(ctx, ip)
    limit(ctx.limiters.api, installation.id)
    now = ctx.now()
    if now - installation.last_seen_at >= LAST_SEEN_THROTTLE:
        installation.last_seen_at = now
        db.commit()
    return Device(installation, db, ctx)


def membership(dev: Device, instance_id: str) -> tuple[Membership, Instance]:
    """404 for unknown and foreign instances alike."""
    row = dev.db.get(Membership, (dev.installation.id, instance_id))
    instance = dev.db.get(Instance, instance_id) if row else None
    if row is None or instance is None:
        raise HTTPException(404, "not_found")
    if instance.blocked:
        raise HTTPException(403, "blocked")
    return row, instance
