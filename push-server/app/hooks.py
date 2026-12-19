"""Paperless-ngx workflow webhook receiver."""

from __future__ import annotations

import asyncio
import logging
import re
from typing import Any

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from starlette.concurrency import run_in_threadpool

from .context import AppContext
from .deps import get_ctx
from .models import Instance
from .paperless import describe_error
from .ratelimit import client_ip
from .security import constant_time_equals, sha256_hex
from .sync import process_webhook_document

log = logging.getLogger("paperdeck.hooks")
router = APIRouter(prefix="/api/v1/hooks", tags=["hooks"])
_DOC_URL_ID = re.compile(r"/documents/(\d+)")
MAX_BODY = 16 * 1024


def extract_doc_id(data: dict[str, Any]) -> int | None:
    """The document id comes from ``{{doc_id}}``; ``{{doc_url}}`` (".../documents/<id>/details") is the fallback."""
    for key in ("doc_id", "document_id", "id"):
        value = data.get(key)
        try:
            if value not in (None, ""):
                return int(str(value).strip())
        except ValueError:
            continue
    if isinstance(data.get("doc_url"), str) and (match := _DOC_URL_ID.search(data["doc_url"])):
        return int(match.group(1))
    return None


async def _parse_body(request: Request) -> dict[str, Any]:
    raw = await request.body()
    if len(raw) > MAX_BODY:
        raise HTTPException(413, "payload too large")
    ctype = request.headers.get("content-type", "")
    if "json" in ctype:
        try:
            data = await request.json()
        except ValueError as exc:
            raise HTTPException(400, "invalid JSON") from exc
        return data if isinstance(data, dict) else {}
    if "form" in ctype:
        form = await request.form()
        return {k: v for k, v in form.items() if isinstance(v, str)}
    return {}


@router.post("/paperless/{instance_id}", status_code=202)
async def paperless_webhook(
    instance_id: str,
    request: Request,
    x_paperdeck_secret: str | None = Header(default=None),
    ctx: AppContext = Depends(get_ctx),
):
    ip = client_ip(request, ctx.settings.trusted_networks)
    wait = ctx.limiters.webhook.check(f"{ip}:{instance_id}")
    if wait > 0:
        raise HTTPException(429, "rate limited", headers={"Retry-After": str(int(wait) + 1)})

    def check() -> bool:
        with ctx.scope() as db:
            inst = db.get(Instance, instance_id)
            expected = inst.webhook_secret_hash if inst and inst.enabled else None
        provided = sha256_hex(x_paperdeck_secret or "")
        # Compare against a dummy when the instance is unknown so timing does not reveal valid ids.
        return constant_time_equals(provided, expected or sha256_hex("invalid")) and expected is not None

    if not await run_in_threadpool(check):
        raise HTTPException(401, "invalid webhook secret")

    doc_id = extract_doc_id(await _parse_body(request))
    if doc_id is None:
        raise HTTPException(422, "payload needs doc_id (or a doc_url containing /documents/<id>)")

    async def work() -> None:
        try:
            await asyncio.wait_for(process_webhook_document(ctx, instance_id, doc_id), timeout=120)
        except Exception as exc:  # noqa: BLE001
            ctx.report_error("webhook", f"processing document {doc_id} failed: {describe_error(exc)}")

    task = asyncio.create_task(work())
    ctx.background.add(task)
    task.add_done_callback(ctx.background.discard)
    return {"accepted": True, "doc": doc_id}
