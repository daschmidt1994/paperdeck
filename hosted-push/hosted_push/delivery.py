"""Turn an installation id and a payload into an FCM send, and remember dead tokens."""

from __future__ import annotations

import logging

from cryptography.exceptions import InvalidTag
from sqlalchemy import update

from .context import Context
from .crypto import new_id
from .fcm import SendResult
from .logging_setup import short
from .models import Installation

log = logging.getLogger(__name__)


def payload(
    kind: str,
    instance_id: str,
    *,
    doc_id: int | None = None,
    key: str | None = None,
    event: str | None = None,
) -> dict[str, str]:
    data = {"v": "1", "src": "hosted", "type": kind, "instance": instance_id, "event": event or new_id()}
    if doc_id is not None:
        data["doc_id"] = str(doc_id)
    if key is not None:
        data["key"] = key
    return data


async def deliver(ctx: Context, installation_id: str, data: dict[str, str]) -> SendResult:
    with ctx.sessions() as db:
        installation = db.get(Installation, installation_id)
        if installation is None or installation.gone_at is not None:
            return SendResult.FAILED
        blob = installation.fcm_token_enc
    try:
        token = ctx.cipher.decrypt(blob, installation_id)
    except (InvalidTag, ValueError):
        log.error(
            "Cannot decrypt the token of installation %s; was HP_ENC_KEY changed?", short(installation_id)
        )
        ctx.counters["push_failed"] += 1
        return SendResult.FAILED
    result = await ctx.fcm.send(token, data)
    ctx.counters[f"push_{result.value}"] += 1
    if result is SendResult.GONE:
        with ctx.sessions() as db:
            # Only if the token was not replaced while the request was in flight.
            db.execute(
                update(Installation)
                .where(Installation.id == installation_id, Installation.fcm_token_enc == blob)
                .values(gone_at=ctx.now())
            )
            db.commit()
        log.info("Installation %s marked gone", short(installation_id))
    return result
