"""REST API for the Android app (``/api/v1``, Bearer token)."""

from __future__ import annotations

import base64
import time
from datetime import UTC, datetime

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from sqlalchemy import and_, or_, select, update
from sqlalchemy.orm import Session
from starlette.concurrency import run_in_threadpool

from . import __version__, schemas, services
from .context import AppContext
from .db import utcnow
from .delivery import deliver_now
from .deps import current_user, get_ctx, get_db
from .domain import TRANSPORTS as AVAILABLE_TRANSPORTS
from .events import emit_event
from .models import ApiToken, Delivery, Device, Event, Instance, Reminder, Rule, User
from .paperless import Connection, PaperlessClient, PaperlessError, describe_error
from .ratelimit import client_ip
from .security import sha256_hex
from .vapid import load_vapid, public_key_b64
from .workflow import ensure_workflow

router = APIRouter(prefix="/api/v1")


def base_of(request: Request) -> str:
    return str(request.base_url).rstrip("/")


# ---------------------------------------------------------------- status / me / vapid


@router.get("/status", response_model=schemas.StatusOut, tags=["status"])
def status(
    request: Request,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    instances = db.scalars(select(Instance).where(Instance.owner_id == user.id).order_by(Instance.name)).all()
    devices = db.scalars(select(Device.id).where(Device.user_id == user.id)).all()
    loops = request.app.state.loops.health()
    return schemas.StatusOut(
        version=__version__,
        time=utcnow(),
        instances=[
            {
                "id": i.id,
                "name": i.name,
                "enabled": i.enabled,
                "reachable": i.reachable,
                "last_ok": i.last_ok.isoformat() if i.last_ok else None,
                "last_error": i.last_error,
                "paperless_version": i.paperless_version,
            }
            for i in instances
        ],
        devices=len(devices),
        loops=loops,
        transports=list(AVAILABLE_TRANSPORTS),
    )


@router.get("/me", response_model=schemas.MeOut, tags=["status"])
def me(user: User = Depends(current_user)):
    return schemas.MeOut(id=user.id, username=user.username, is_admin=user.is_admin, locale=user.locale)


@router.get("/vapid", response_model=schemas.VapidOut, tags=["status"])
def vapid(_: User = Depends(current_user), ctx: AppContext = Depends(get_ctx)):
    return schemas.VapidOut(public_key=public_key_b64(load_vapid(ctx)))


# ---------------------------------------------------------------- instances


@router.get("/instances", response_model=list[schemas.InstanceOut], tags=["instances"])
def list_instances(
    request: Request,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    rows = db.scalars(select(Instance).where(Instance.owner_id == user.id).order_by(Instance.name)).all()
    return [services.instance_out(ctx, i, base_of(request)) for i in rows]


@router.post("/instances", response_model=schemas.InstanceCreated, status_code=201, tags=["instances"])
def create_instance(
    data: schemas.InstanceIn,
    request: Request,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    inst, secret = services.create_instance(db, ctx, user, data)
    db.commit()
    out = services.instance_out(ctx, inst, base_of(request))
    return schemas.InstanceCreated(**out.model_dump(), webhook_secret=secret)


@router.get("/instances/{instance_id}", response_model=schemas.InstanceOut, tags=["instances"])
def get_instance(
    instance_id: str,
    request: Request,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    return services.instance_out(ctx, services.get_owned_instance(db, user, instance_id), base_of(request))


@router.patch("/instances/{instance_id}", response_model=schemas.InstanceOut, tags=["instances"])
def patch_instance(
    instance_id: str,
    data: schemas.InstancePatch,
    request: Request,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    inst = services.get_owned_instance(db, user, instance_id)
    services.update_instance(db, ctx, inst, data)
    db.commit()
    return services.instance_out(ctx, inst, base_of(request))


@router.delete("/instances/{instance_id}", status_code=204, tags=["instances"])
def delete_instance(instance_id: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.delete(services.get_owned_instance(db, user, instance_id))
    db.commit()


@router.post(
    "/instances/{instance_id}/rotate-webhook-secret",
    response_model=schemas.InstanceCreated,
    tags=["instances"],
)
def rotate_secret(
    instance_id: str,
    request: Request,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    inst = services.get_owned_instance(db, user, instance_id)
    secret = services.rotate_webhook_secret(inst)
    db.commit()
    out = services.instance_out(ctx, inst, base_of(request))
    return schemas.InstanceCreated(**out.model_dump(), webhook_secret=secret)


async def test_instance_connection(
    ctx: AppContext, instance_id: str, user_id: str
) -> schemas.InstanceTestResult:
    def load() -> Connection:
        with ctx.scope() as db:
            inst = db.get(Instance, instance_id)
            if inst is None or inst.owner_id != user_id:
                raise services.not_found("instance")
            return Connection.from_instance(inst, ctx.crypto)

    conn = await run_in_threadpool(load)
    started = time.monotonic()
    try:
        async with PaperlessClient(conn, timeout=15.0) as client:
            info = await client.probe()
    except PaperlessError as exc:
        return schemas.InstanceTestResult(ok=False, error=describe_error(exc))
    latency = int((time.monotonic() - started) * 1000)

    def store() -> None:
        with ctx.scope() as db:
            inst = db.get(Instance, instance_id)
            if inst is not None:
                inst.paperless_version = (info["version"] or inst.paperless_version or "")[:50] or None
                inst.api_version = info["api_version"] or inst.api_version

    await run_in_threadpool(store)
    return schemas.InstanceTestResult(
        ok=True,
        version=info["version"],
        api_version=info["api_version"],
        document_count=info["document_count"],
        latency_ms=latency,
    )


@router.post("/instances/{instance_id}/test", response_model=schemas.InstanceTestResult, tags=["instances"])
async def test_instance(
    instance_id: str, user: User = Depends(current_user), ctx: AppContext = Depends(get_ctx)
):
    return await test_instance_connection(ctx, instance_id, user.id)


async def setup_workflow(
    ctx: AppContext, instance_id: str, user_id: str, body: schemas.WorkflowRequest, fallback_base: str
) -> schemas.WorkflowResult:
    def prepare() -> tuple[Connection, str, str | None]:
        with ctx.scope() as db:
            inst = db.get(Instance, instance_id)
            if inst is None or inst.owner_id != user_id:
                raise services.not_found("instance")
            if body.rotate_secret:
                secret = services.rotate_webhook_secret(inst)
            elif body.webhook_secret and inst.webhook_secret_hash == sha256_hex(body.webhook_secret):
                secret = body.webhook_secret
            else:
                raise services.bad_request(
                    "the plain webhook secret is only known once: pass the current webhook_secret or set rotate_secret=true"
                )
            return Connection.from_instance(inst, ctx.crypto), secret, secret if body.rotate_secret else None

    conn, secret, rotated = await run_in_threadpool(prepare)
    url = services.webhook_url(ctx, instance_id, fallback_base)
    try:
        workflow_id, created = await ensure_workflow(conn, url, secret)
    except PaperlessError as exc:
        raise HTTPException(502, describe_error(exc)) from exc
    return schemas.WorkflowResult(
        workflow_id=workflow_id,
        created=created,
        secret_rotated=rotated is not None,
        webhook_secret=rotated,
        webhook_url=url,
    )


@router.post(
    "/instances/{instance_id}/paperless-workflow", response_model=schemas.WorkflowResult, tags=["instances"]
)
async def paperless_workflow(
    instance_id: str,
    request: Request,
    body: schemas.WorkflowRequest | None = None,
    user: User = Depends(current_user),
    ctx: AppContext = Depends(get_ctx),
):
    return await setup_workflow(
        ctx, instance_id, user.id, body or schemas.WorkflowRequest(), base_of(request)
    )


# ---------------------------------------------------------------- devices


def _owned_device(db: Session, user: User, device_id: str) -> Device:
    device = db.get(Device, device_id)
    if device is None or device.user_id != user.id:
        raise services.not_found("device")
    return device


@router.get("/devices", response_model=list[schemas.DeviceOut], tags=["devices"])
def list_devices(user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.scalars(select(Device).where(Device.user_id == user.id).order_by(Device.name)).all()
    return [services.device_out(d) for d in rows]


@router.post("/devices", response_model=schemas.DeviceOut, status_code=201, tags=["devices"])
def create_device(
    data: schemas.DeviceIn,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    device = services.create_device(db, ctx, user, data)
    db.commit()
    return services.device_out(device)


@router.get("/devices/{device_id}", response_model=schemas.DeviceOut, tags=["devices"])
def get_device(device_id: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    return services.device_out(_owned_device(db, user, device_id))


@router.patch("/devices/{device_id}", response_model=schemas.DeviceOut, tags=["devices"])
def patch_device(
    device_id: str,
    data: schemas.DevicePatch,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    device = _owned_device(db, user, device_id)
    services.update_device(db, ctx, user, device, data)
    db.commit()
    return services.device_out(device)


@router.delete("/devices/{device_id}", status_code=204, tags=["devices"])
def delete_device(device_id: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.delete(_owned_device(db, user, device_id))
    db.commit()


async def send_test(ctx: AppContext, device_id: str, user_id: str) -> schemas.DeviceTestResult:
    def create() -> tuple[str, str | None]:
        with ctx.scope() as db:
            device = db.get(Device, device_id)
            if device is None or device.user_id != user_id:
                raise services.not_found("device")
            event = emit_event(
                db,
                ctx,
                type="test",
                route="device",
                device=device,
                dedup_key=f"test:{device.id}:{time.time_ns()}",
                payload={},
            )
            assert event is not None
            delivery = db.scalar(select(Delivery).where(Delivery.event_id == event.id))
            return event.id, delivery.id if delivery else None

    event_id, delivery_id = await run_in_threadpool(create)
    status_ = await deliver_now(ctx, delivery_id) if delivery_id else None

    def error_of() -> str | None:
        with ctx.scope() as db:
            d = db.get(Delivery, delivery_id) if delivery_id else None
            return d.last_error if d else None

    return schemas.DeviceTestResult(
        event_id=event_id, delivery_id=delivery_id, status=status_, error=await run_in_threadpool(error_of)
    )


@router.post("/devices/{device_id}/test", response_model=schemas.DeviceTestResult, tags=["devices"])
async def test_device(device_id: str, user: User = Depends(current_user), ctx: AppContext = Depends(get_ctx)):
    return await send_test(ctx, device_id, user.id)


# ---------------------------------------------------------------- rules


def _owned_rule(db: Session, user: User, rule_id: str) -> Rule:
    rule = db.get(Rule, rule_id)
    if rule is None or rule.user_id != user.id:
        raise services.not_found("rule")
    return rule


@router.get("/rules", response_model=list[schemas.RuleOut], tags=["rules"])
def list_rules(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return list(db.scalars(select(Rule).where(Rule.user_id == user.id).order_by(Rule.created_at)).all())


@router.post("/rules", response_model=schemas.RuleOut, status_code=201, tags=["rules"])
def create_rule(data: schemas.RuleIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    rule = services.create_rule(db, user, data)
    db.commit()
    return rule


@router.get("/rules/{rule_id}", response_model=schemas.RuleOut, tags=["rules"])
def get_rule(rule_id: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    return _owned_rule(db, user, rule_id)


@router.patch("/rules/{rule_id}", response_model=schemas.RuleOut, tags=["rules"])
def patch_rule(
    rule_id: str, data: schemas.RulePatch, user: User = Depends(current_user), db: Session = Depends(get_db)
):
    rule = _owned_rule(db, user, rule_id)
    services.update_rule(db, user, rule, data)
    db.commit()
    return rule


@router.delete("/rules/{rule_id}", status_code=204, tags=["rules"])
def delete_rule(rule_id: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.delete(_owned_rule(db, user, rule_id))
    db.commit()


# ---------------------------------------------------------------- reminders


def _owned_reminder(db: Session, user: User, reminder_id: str) -> Reminder:
    rem = db.get(Reminder, reminder_id)
    if rem is None or rem.user_id != user.id:
        raise services.not_found("reminder")
    return rem


@router.get("/reminders", response_model=list[schemas.ReminderOut], tags=["reminders"])
def list_reminders(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return list(
        db.scalars(select(Reminder).where(Reminder.user_id == user.id).order_by(Reminder.created_at)).all()
    )


@router.post("/reminders", response_model=schemas.ReminderOut, status_code=201, tags=["reminders"])
def create_reminder(
    data: schemas.ReminderIn, user: User = Depends(current_user), db: Session = Depends(get_db)
):
    rem = services.create_reminder(db, user, data)
    db.commit()
    return rem


@router.get("/reminders/{reminder_id}", response_model=schemas.ReminderOut, tags=["reminders"])
def get_reminder(reminder_id: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    return _owned_reminder(db, user, reminder_id)


@router.patch("/reminders/{reminder_id}", response_model=schemas.ReminderOut, tags=["reminders"])
def patch_reminder(
    reminder_id: str,
    data: schemas.ReminderPatch,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    rem = _owned_reminder(db, user, reminder_id)
    services.update_reminder(db, user, rem, data)
    db.commit()
    return rem


@router.delete("/reminders/{reminder_id}", status_code=204, tags=["reminders"])
def delete_reminder(reminder_id: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.delete(_owned_reminder(db, user, reminder_id))
    db.commit()


# ---------------------------------------------------------------- events (history, read state)


def _encode_cursor(created: datetime, delivery_id: str) -> str:
    return base64.urlsafe_b64encode(f"{created.isoformat()}|{delivery_id}".encode()).decode()


def _decode_cursor(cursor: str) -> tuple[datetime, str]:
    try:
        raw = base64.urlsafe_b64decode(cursor.encode()).decode()
        ts, delivery_id = raw.split("|", 1)
        return datetime.fromisoformat(ts).astimezone(UTC), delivery_id
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(422, "invalid cursor") from exc


@router.get("/events", response_model=schemas.EventPage, tags=["events"])
def list_events(
    device: str | None = None,
    unread: bool = False,
    cursor: str | None = None,
    limit: int = Query(default=50, ge=1, le=200),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    query = (
        select(Delivery, Event)
        .join(Event, Event.id == Delivery.event_id)
        .join(Device, Device.id == Delivery.device_id)
        .where(Device.user_id == user.id, Delivery.status != "suppressed")
    )
    if device:
        query = query.where(Delivery.device_id == device)
    if unread:
        query = query.where(Delivery.read_at.is_(None))
    if cursor:
        ts, did = _decode_cursor(cursor)
        query = query.where(or_(Delivery.created_at < ts, and_(Delivery.created_at == ts, Delivery.id < did)))
    rows = db.execute(query.order_by(Delivery.created_at.desc(), Delivery.id.desc()).limit(limit + 1)).all()
    page, more = rows[:limit], len(rows) > limit
    items = [
        schemas.EventItem(
            id=e.id,
            delivery_id=d.id,
            device_id=d.device_id,
            type=e.type,
            instance=e.instance_id,
            doc=e.doc_id,
            prio=d.priority,
            ts=e.created_at,
            status=d.status,
            read=d.read_at is not None,
            rule=d.rule_id,
        )
        for d, e in page
    ]
    next_cursor = _encode_cursor(page[-1][0].created_at, page[-1][0].id) if more and page else None
    return schemas.EventPage(items=items, next_cursor=next_cursor)


def _own_delivery_ids(user: User, device: str | None):
    q = select(Delivery.id).join(Device, Device.id == Delivery.device_id).where(Device.user_id == user.id)
    return q.where(Delivery.device_id == device) if device else q


@router.post("/events/read-all", status_code=200, tags=["events"])
def read_all(
    body: schemas.ReadAllRequest | None = None,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    ids = _own_delivery_ids(user, body.device if body else None)
    result = db.execute(
        update(Delivery).where(Delivery.id.in_(ids), Delivery.read_at.is_(None)).values(read_at=utcnow())
    )
    db.commit()
    return {"marked": result.rowcount}


@router.post("/events/{event_id}/read", status_code=200, tags=["events"])
def read_event(
    event_id: str,
    device: str | None = None,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    ids = _own_delivery_ids(user, device).where(Delivery.event_id == event_id)
    if not db.scalar(ids.limit(1)):
        raise services.not_found("event")
    result = db.execute(
        update(Delivery).where(Delivery.id.in_(ids), Delivery.read_at.is_(None)).values(read_at=utcnow())
    )
    db.commit()
    return {"marked": result.rowcount}


# ---------------------------------------------------------------- tokens


@router.get("/tokens", response_model=list[schemas.TokenOut], tags=["tokens"])
def list_tokens(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return list(
        db.scalars(select(ApiToken).where(ApiToken.user_id == user.id, ApiToken.revoked.is_(False))).all()
    )


@router.post("/tokens", response_model=schemas.TokenCreated, status_code=201, tags=["tokens"])
def create_token(
    data: schemas.TokenIn,
    request: Request,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    wait = ctx.limiters.token.check(f"{user.id}:{client_ip(request, ctx.settings.trusted_networks)}")
    if wait > 0:
        raise HTTPException(429, "too many token requests", headers={"Retry-After": str(int(wait) + 1)})
    row, token = services.create_token(db, user, data.name)
    db.commit()
    return schemas.TokenCreated(**schemas.TokenOut.model_validate(row).model_dump(), token=token)


@router.delete("/tokens/{token_id}", status_code=204, tags=["tokens"])
def revoke_token(token_id: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    row = db.get(ApiToken, token_id)
    if row is None or row.user_id != user.id:
        raise services.not_found("token")
    row.revoked = True
    db.commit()
