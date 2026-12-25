"""The webhook called by the Paperless-ngx workflow "Document Added"."""

from __future__ import annotations

import asyncio
import json
import logging
from datetime import timedelta
from urllib.parse import parse_qs

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.orm import Session

from .context import Context
from .crypto import new_id, user_hash
from .delivery import deliver, payload
from .deps import auth_failed, check_auth_budget, context, database, limit, verify_instance_secret
from .logging_setup import short
from .models import Event, Installation, Membership
from .schemas import MAX_DOC_ID, Accepted

log = logging.getLogger(__name__)
router = APIRouter(prefix="/v1/hooks", tags=["webhook"])

DEDUP_WINDOW = timedelta(hours=24)
EVENT_TYPE = "document_added"


async def _fields(request: Request) -> dict:
    """Form data, JSON body or query parameters, in that order: the first one carrying doc_id wins."""
    content_type = request.headers.get("content-type", "").split(";")[0].strip().lower()
    body = await request.body()
    try:
        if content_type == "application/x-www-form-urlencoded":
            form = {
                k: v[0] for k, v in parse_qs(body.decode(), keep_blank_values=True, max_num_fields=20).items()
            }
            if "doc_id" in form:
                return form
        elif content_type == "application/json" and body:
            data = json.loads(body)
            if not isinstance(data, dict):
                raise HTTPException(400, "bad_request")
            if "doc_id" in data:
                return data
    except (ValueError, RecursionError):
        raise HTTPException(400, "bad_request") from None
    return dict(request.query_params)


def _parse(fields: dict) -> tuple[int, str]:
    raw, user = fields.get("doc_id"), fields.get("user")
    if isinstance(raw, str) and raw.isascii() and raw.isdigit() and len(raw) <= 19:
        raw = int(raw)
    if type(raw) is not int or not 1 <= raw <= MAX_DOC_ID:
        raise HTTPException(422, "validation_error")
    user = "" if user is None else user
    if not isinstance(user, str) or len(user) > 150 or any("\ud800" <= c <= "\udfff" for c in user):
        raise HTTPException(422, "validation_error")
    return raw, user


async def _fan_out(ctx: Context, recipients: list[str], data: dict[str, str]) -> None:
    await asyncio.gather(*(deliver(ctx, installation_id, data) for installation_id in recipients))


@router.post("/{instance_id}", status_code=202, response_model=Accepted)
async def webhook(
    instance_id: str,
    request: Request,
    ctx: Context = Depends(context),
    db: Session = Depends(database),
) -> Accepted:
    ip = check_auth_budget(request, ctx)
    fields = await _fields(request)  # before the first query, so nothing awaits mid-transaction
    instance = verify_instance_secret(db, instance_id, request.headers.get("x-paperdeck-secret", ""))
    if instance is None:
        raise auth_failed(ctx, ip)
    if instance.blocked:
        raise HTTPException(403, "blocked")
    # Only authenticated calls count, so a stranger cannot exhaust an instance's budget.
    limit(ctx.limiters.webhook, instance.id)
    doc_id, username = _parse(fields)
    now = ctx.now()
    instance.last_hook_at = now
    duplicate = db.scalar(
        select(Event.id)
        .where(
            Event.instance_id == instance.id,
            Event.type == EVENT_TYPE,
            Event.doc_id == doc_id,
            Event.created_at > now - DEDUP_WINDOW,
        )
        .limit(1)
    )
    if duplicate:
        db.commit()
        return Accepted()
    event_id = new_id()
    db.add(Event(id=event_id, instance_id=instance.id, type=EVENT_TYPE, doc_id=doc_id, created_at=now))
    query = (
        select(Membership.installation_id)
        .join(Installation, Installation.id == Membership.installation_id)
        .where(
            Membership.instance_id == instance.id,
            Membership.enabled.is_(True),
            Membership.user_hash.is_not(None),
            Installation.gone_at.is_(None),
        )
    )
    if username:
        query = query.where(Membership.user_hash == user_hash(instance.salt, username))
    recipients = list(db.scalars(query))
    db.commit()
    ctx.counters["webhooks"] += 1
    log.info("Webhook for instance %s: %d recipient(s)", short(instance.id), len(recipients))
    if recipients:
        data = payload(EVENT_TYPE, instance.id, doc_id=doc_id, event=event_id)
        ctx.spawn(_fan_out(ctx, recipients, data))
    return Accepted()
