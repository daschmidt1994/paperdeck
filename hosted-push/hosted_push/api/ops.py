"""Liveness, readiness and optional Prometheus metrics."""

from __future__ import annotations

import hmac

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import PlainTextResponse
from sqlalchemy import select
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from ..context import Context
from ..deps import auth_failed, check_auth_budget, context, database
from ..models import Installation
from ..schemas import Status
from ..stats import collect

router = APIRouter(tags=["operations"])


@router.get("/healthz", response_model=Status)
async def healthz() -> Status:
    return Status(status="ok")


@router.get("/readyz", response_model=Status)
async def readyz(db: Session = Depends(database)) -> Status:
    try:
        db.execute(select(Installation.id).limit(1))
    except SQLAlchemyError:
        raise HTTPException(503, "database_unavailable") from None
    return Status(status="ready")


@router.get("/metrics", response_class=PlainTextResponse, include_in_schema=False)
async def metrics(request: Request, ctx: Context = Depends(context), db: Session = Depends(database)) -> str:
    if ctx.settings.metrics_token is None:
        raise HTTPException(404, "not_found")
    ip = check_auth_budget(request, ctx)
    expected = f"Bearer {ctx.settings.metrics_token.get_secret_value()}"
    if not hmac.compare_digest(request.headers.get("authorization", "").encode(), expected.encode()):
        raise auth_failed(ctx, ip)
    lines = [f"hosted_push_{name} {value}" for name, value in collect(db).items()]
    lines += [f"hosted_push_{name}_total {value}" for name, value in sorted(ctx.counters.items())]
    return "\n".join(lines) + "\n"
