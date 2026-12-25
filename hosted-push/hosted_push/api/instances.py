"""Instances (one Paperless-ngx server each), subscriptions and the test push."""

from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import delete, func, select

from ..crypto import hash_secret, new_id, new_salt, new_secret, user_hash
from ..delivery import deliver, payload
from ..deps import (
    Device,
    auth_failed,
    check_auth_budget,
    device,
    limit,
    membership,
    verify_instance_secret,
)
from ..logging_setup import short
from ..models import Instance, Membership, Reminder
from ..schemas import (
    Accepted,
    Empty,
    InstanceCreated,
    InstanceRef,
    JoinIn,
    QuietHours,
    SecretOut,
    SubscriptionIn,
    SubscriptionOut,
)

log = logging.getLogger(__name__)
router = APIRouter(prefix="/v1/instances", tags=["instances"])


def _check_instance_limit(dev: Device) -> None:
    count = dev.db.scalar(
        select(func.count()).select_from(Membership).where(Membership.installation_id == dev.installation.id)
    )
    if count >= dev.ctx.settings.max_instances_per_installation:
        raise HTTPException(409, "instance_limit")


@router.post("", status_code=201, response_model=InstanceCreated)
async def create_instance(body: Empty, dev: Device = Depends(device)) -> InstanceCreated:
    limit(dev.ctx.limiters.instance_create, dev.installation.id)
    _check_instance_limit(dev)
    instance_id, secret, now = new_id(), new_secret(), dev.ctx.now()
    dev.db.add(
        Instance(
            id=instance_id,
            webhook_secret_hash=hash_secret(secret),
            salt=new_salt(),
            created_at=now,
        )
    )
    dev.db.flush()
    dev.db.add(Membership(installation_id=dev.installation.id, instance_id=instance_id, created_at=now))
    dev.db.commit()
    log.info("Instance %s created", short(instance_id))
    return InstanceCreated(
        instance_id=instance_id,
        webhook_secret=secret,
        webhook_url=f"{dev.ctx.settings.public_url}/v1/hooks/{instance_id}",
    )


@router.post("/{instance_id}/join", response_model=InstanceRef)
async def join(
    instance_id: str, body: JoinIn, request: Request, dev: Device = Depends(device)
) -> InstanceRef:
    ip = check_auth_budget(request, dev.ctx)
    instance = verify_instance_secret(dev.db, instance_id, body.webhook_secret)
    if instance is None:
        raise auth_failed(dev.ctx, ip)
    if instance.blocked:
        raise HTTPException(403, "blocked")
    if dev.db.get(Membership, (dev.installation.id, instance_id)) is None:
        members = dev.db.scalar(
            select(func.count()).select_from(Membership).where(Membership.instance_id == instance_id)
        )
        if members >= dev.ctx.settings.max_installations_per_instance:
            raise HTTPException(409, "instance_full")
        _check_instance_limit(dev)
        dev.db.add(
            Membership(installation_id=dev.installation.id, instance_id=instance_id, created_at=dev.ctx.now())
        )
        instance.orphaned_at = None
        dev.db.commit()
    return InstanceRef(instance_id=instance_id)


@router.post("/{instance_id}/rotate-secret", response_model=SecretOut)
async def rotate_secret(instance_id: str, dev: Device = Depends(device)) -> SecretOut:
    _, instance = membership(dev, instance_id)
    secret = new_secret()
    instance.webhook_secret_hash = hash_secret(secret)
    dev.db.commit()
    log.info("Webhook secret of instance %s rotated", short(instance_id))
    return SecretOut(webhook_secret=secret)


@router.put("/{instance_id}/subscription", response_model=SubscriptionOut)
async def put_subscription(
    instance_id: str, body: SubscriptionIn, dev: Device = Depends(device)
) -> SubscriptionOut:
    row, instance = membership(dev, instance_id)
    row.user_hash = user_hash(instance.salt, body.username)
    row.enabled = body.enabled
    quiet: QuietHours | None = body.quiet_hours
    row.quiet_start = quiet.start if quiet else None
    row.quiet_end = quiet.end if quiet else None
    row.quiet_tz = quiet.tz if quiet else None
    dev.db.commit()
    return SubscriptionOut(instance_id=instance_id, enabled=body.enabled, quiet_hours=quiet)


@router.delete("/{instance_id}/subscription", status_code=204)
async def delete_subscription(instance_id: str, dev: Device = Depends(device)) -> Response:
    # Deliberately also works for blocked instances: users can always remove their data.
    row = dev.db.get(Membership, (dev.installation.id, instance_id))
    if row is not None:
        dev.db.execute(
            delete(Reminder).where(
                Reminder.installation_id == dev.installation.id, Reminder.instance_id == instance_id
            )
        )
        dev.db.delete(row)
        dev.db.flush()
        remaining = dev.db.scalar(
            select(func.count()).select_from(Membership).where(Membership.instance_id == instance_id)
        )
        if not remaining:
            dev.db.get(Instance, instance_id).orphaned_at = dev.ctx.now()
        dev.db.commit()
    return Response(status_code=204)


@router.post("/{instance_id}/test", status_code=202, response_model=Accepted)
async def test_push(instance_id: str, dev: Device = Depends(device)) -> Accepted:
    membership(dev, instance_id)
    if dev.installation.gone_at is not None:
        raise HTTPException(409, "token_gone")
    limit(dev.ctx.limiters.test_push, dev.installation.id)
    dev.ctx.spawn(deliver(dev.ctx, dev.installation.id, payload("test", instance_id)))
    return Accepted()
