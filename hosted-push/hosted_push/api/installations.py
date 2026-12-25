"""Device registration and self-management."""

from __future__ import annotations

import logging
from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from ..context import Context
from ..crypto import hash_secret, new_id, new_secret
from ..deps import Device, address, context, database, device, limit
from ..integrity import IntegrityRejected, IntegrityUnavailable
from ..logging_setup import short
from ..models import Challenge, Installation, Membership
from ..schemas import ChallengeOut, InstallationCreated, InstallationIn, InstallationOut, InstallationPatch

log = logging.getLogger(__name__)
router = APIRouter(prefix="/v1/installations", tags=["installations"])

NONCE_TTL = timedelta(minutes=5)
MAX_OPEN_CHALLENGES = 10_000


@router.post("/challenge", response_model=ChallengeOut)
async def challenge(
    request: Request, ctx: Context = Depends(context), db: Session = Depends(database)
) -> ChallengeOut:
    limit(ctx.limiters.challenge, address(request, ctx))
    now = ctx.now()
    db.execute(delete(Challenge).where(Challenge.expires_at < now))
    if db.scalar(select(func.count()).select_from(Challenge)) >= MAX_OPEN_CHALLENGES:
        raise HTTPException(429, "rate_limited", headers={"Retry-After": "60"})
    nonce, expires = new_secret(), now + NONCE_TTL
    db.add(Challenge(nonce_hash=hash_secret(nonce), expires_at=expires))
    db.commit()
    return ChallengeOut(nonce=nonce, expires_at=expires)


@router.post("", status_code=201, response_model=InstallationCreated)
async def register(
    body: InstallationIn,
    request: Request,
    ctx: Context = Depends(context),
    db: Session = Depends(database),
) -> InstallationCreated:
    limit(ctx.limiters.register, address(request, ctx))
    # Consume the nonce before asking Google: one attempt per nonce, whatever the outcome.
    consumed = db.execute(
        delete(Challenge).where(
            Challenge.nonce_hash == hash_secret(body.nonce), Challenge.expires_at >= ctx.now()
        )
    ).rowcount
    db.commit()
    if not consumed:
        raise HTTPException(403, "integrity_failed")
    if ctx.integrity is not None:
        if not body.integrity_token:
            raise HTTPException(403, "integrity_failed")
        try:
            await ctx.integrity.verify(body.integrity_token, body.nonce)
        except IntegrityRejected as exc:
            log.info("Registration refused by Play Integrity: %s", exc)
            ctx.counters["integrity_failed"] += 1
            raise HTTPException(403, "integrity_failed") from None
        except IntegrityUnavailable:
            raise HTTPException(503, "integrity_unavailable", headers={"Retry-After": "60"}) from None

    installation_id, secret, now = new_id(), new_secret(), ctx.now()
    db.add(
        Installation(
            id=installation_id,
            secret_hash=hash_secret(secret),
            fcm_token_enc=ctx.cipher.encrypt(body.fcm_token, installation_id),
            platform=body.platform,
            locale=body.locale,
            created_at=now,
            last_seen_at=now,
        )
    )
    db.commit()
    log.info("Installation %s registered", short(installation_id))
    return InstallationCreated(installation_id=installation_id, installation_secret=secret)


def _out(dev: Device) -> InstallationOut:
    row = dev.installation
    count = dev.db.scalar(
        select(func.count()).select_from(Membership).where(Membership.installation_id == row.id)
    )
    return InstallationOut(
        id=row.id,
        platform=row.platform,
        locale=row.locale,
        created_at=row.created_at,
        last_seen_at=row.last_seen_at,
        instance_count=count,
    )


@router.get("/me", response_model=InstallationOut)
async def get_me(dev: Device = Depends(device)) -> InstallationOut:
    return _out(dev)


@router.patch("/me", response_model=InstallationOut)
async def patch_me(body: InstallationPatch, dev: Device = Depends(device)) -> InstallationOut:
    row = dev.installation
    if body.fcm_token is not None:
        row.fcm_token_enc = dev.ctx.cipher.encrypt(body.fcm_token, row.id)
        row.gone_at = None
    if body.locale is not None:
        row.locale = body.locale
    dev.db.commit()
    return _out(dev)


@router.delete("/me", status_code=204)
async def delete_me(dev: Device = Depends(device)) -> Response:
    installation_id = dev.installation.id
    dev.db.delete(dev.installation)  # memberships and reminders cascade in the database
    dev.db.commit()
    log.info("Installation %s deleted by its owner", short(installation_id))
    return Response(status_code=204)
