"""FastAPI dependencies: context, database session, API-token authentication."""

from __future__ import annotations

from collections.abc import Iterator
from datetime import timedelta

from fastapi import Depends, Header, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.orm import Session

from .context import AppContext
from .db import utcnow
from .models import ApiToken, User
from .ratelimit import client_ip
from .security import sha256_hex


def get_ctx(request: Request) -> AppContext:
    return request.app.state.ctx


def get_db(ctx: AppContext = Depends(get_ctx)) -> Iterator[Session]:
    """Request-scoped session. Handlers commit explicitly; anything uncommitted is rolled back."""
    session = ctx.session_factory()
    try:
        yield session
    except Exception:
        session.rollback()
        raise
    finally:
        session.close()


def current_user(
    request: Request,
    authorization: str | None = Header(default=None),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
) -> User:
    token = None
    if authorization and authorization.lower().startswith("bearer "):
        token = authorization[7:].strip()
    row = None
    if token:
        row = db.scalar(
            select(ApiToken).where(ApiToken.token_hash == sha256_hex(token), ApiToken.revoked.is_(False))
        )
    if row is None:
        wait = ctx.limiters.api_auth_failures.check(client_ip(request, ctx.settings.trusted_networks))
        if wait > 0:
            raise HTTPException(
                429, "too many failed authentication attempts", headers={"Retry-After": str(int(wait) + 1)}
            )
        raise HTTPException(401, "invalid or missing API token", headers={"WWW-Authenticate": "Bearer"})
    now = utcnow()
    if row.last_used_at is None or now - row.last_used_at > timedelta(minutes=5):
        row.last_used_at = now
        db.commit()
    user = db.get(User, row.user_id)
    if user is None:
        raise HTTPException(401, "invalid or missing API token")
    return user
