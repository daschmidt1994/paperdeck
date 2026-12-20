"""Business logic shared by the REST API, the admin UI and the CLI."""

from __future__ import annotations

import logging
import re
from urllib.parse import urlparse

from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import schemas
from .conditions import validate_tree
from .context import AppContext
from .domain import DEFAULT_RULE_EVENTS, RULE_EVENT_TYPES, valid_timezone
from .models import ApiToken, Device, Instance, Reminder, Rule, User
from .reminders import initial_next_run, validate_config
from .security import (
    b64url_decode,
    hash_password,
    new_api_token,
    new_webhook_secret,
    sha256_hex,
    write_private_file,
)

log = logging.getLogger("paperdeck.services")
_TOPIC = re.compile(r"^[-_A-Za-z0-9]{1,64}$")


def bad_request(message: str, status: int = 400) -> HTTPException:
    return HTTPException(status_code=status, detail=message)


def not_found(what: str) -> HTTPException:
    return HTTPException(status_code=404, detail=f"{what} not found")


# ---------------------------------------------------------------- users & tokens


def ensure_admin(ctx: AppContext) -> None:
    """Create the first admin on an empty database (password from env or generated into the data dir)."""
    with ctx.scope() as db:
        if db.scalar(select(User.id).limit(1)):
            return
        password = ctx.settings.admin_password
        generated = password is None
        if generated:
            import secrets

            password = secrets.token_urlsafe(18)
            path = ctx.settings.data_dir / "initial-admin-password.txt"
            write_private_file(path, password + "\n")
            log.warning("no PAPERDECK_ADMIN_PASSWORD set; initial admin password written to %s", path)
        db.add(
            User(username=ctx.settings.admin_user, password_hash=hash_password(password or ""), is_admin=True)
        )
        log.info("created admin user %s", ctx.settings.admin_user)


def create_user(
    db: Session, username: str, password: str, *, is_admin: bool = False, locale: str = "en"
) -> User:
    username = username.strip()
    if not username or len(username) > 100:
        raise bad_request("username must be 1-100 characters")
    if len(password) < 8:
        raise bad_request("password must be at least 8 characters")
    if db.scalar(select(User.id).where(User.username == username)):
        raise bad_request("username already exists", 409)
    user = User(username=username, password_hash=hash_password(password), is_admin=is_admin, locale=locale)
    db.add(user)
    db.flush()
    return user


def create_token(db: Session, user: User, name: str) -> tuple[ApiToken, str]:
    token = new_api_token()
    row = ApiToken(user_id=user.id, name=name, token_hash=sha256_hex(token), prefix=token[:8])
    db.add(row)
    db.flush()
    return row, token


# ---------------------------------------------------------------- instances


def webhook_url(ctx: AppContext, instance_id: str, fallback_base: str | None = None) -> str:
    base = ctx.settings.public_base or (fallback_base or "").rstrip("/")
    return f"{base}/api/v1/hooks/paperless/{instance_id}"


def instance_out(ctx: AppContext, inst: Instance, fallback_base: str | None = None) -> schemas.InstanceOut:
    headers = ctx.crypto.decrypt_json(inst.headers_enc) if inst.headers_enc else {}
    return schemas.InstanceOut(
        id=inst.id,
        name=inst.name,
        base_url=inst.base_url,
        verify_tls=inst.verify_tls,
        has_ca=bool(inst.ca_pem),
        header_names=sorted(headers),
        poll_interval=inst.poll_interval,
        enabled=inst.enabled,
        paperless_version=inst.paperless_version,
        api_version=inst.api_version,
        reachable=inst.reachable,
        last_ok=inst.last_ok,
        last_error=inst.last_error,
        last_webhook_at=(inst.state or {}).get("last_webhook_at"),
        webhook_url=webhook_url(ctx, inst.id, fallback_base),
        created_at=inst.created_at,
    )


def create_instance(
    db: Session, ctx: AppContext, user: User, data: schemas.InstanceIn
) -> tuple[Instance, str]:
    secret = new_webhook_secret()
    inst = Instance(
        owner_id=user.id,
        name=data.name,
        base_url=data.base_url,
        token_enc=ctx.crypto.encrypt(data.token),
        headers_enc=ctx.crypto.encrypt_json(data.headers) if data.headers else None,
        ca_pem=data.ca_pem or None,
        verify_tls=data.verify_tls,
        poll_interval=data.poll_interval or ctx.settings.default_poll_seconds,
        enabled=data.enabled,
        webhook_secret_hash=sha256_hex(secret),
        state={},
    )
    db.add(inst)
    db.flush()
    # A fresh instance would otherwise notify about nothing until the user writes a rule.
    db.add(
        Rule(
            user_id=user.id,
            instance_id=inst.id,
            name="Default",
            event_types=[e.value for e in DEFAULT_RULE_EVENTS],
            priority="default",
        )
    )
    db.flush()
    return inst, secret


def update_instance(db: Session, ctx: AppContext, inst: Instance, data: schemas.InstancePatch) -> None:
    fields = data.model_fields_set
    if data.name is not None:
        inst.name = data.name
    if data.base_url is not None and data.base_url != inst.base_url:
        inst.base_url = data.base_url
        inst.state = {}  # a different server: start over with a fresh baseline
        inst.reachable, inst.last_error, inst.fail_count = None, None, 0
    if data.token is not None:
        inst.token_enc = ctx.crypto.encrypt(data.token)
    if "headers" in fields:
        inst.headers_enc = ctx.crypto.encrypt_json(data.headers) if data.headers else None
    if "ca_pem" in fields:
        inst.ca_pem = data.ca_pem or None
    if data.verify_tls is not None:
        inst.verify_tls = data.verify_tls
    if data.poll_interval is not None:
        inst.poll_interval = data.poll_interval
    if data.enabled is not None:
        inst.enabled = data.enabled


def get_owned_instance(db: Session, user: User, instance_id: str) -> Instance:
    inst = db.get(Instance, instance_id)
    if inst is None or inst.owner_id != user.id:
        raise not_found("instance")
    return inst


def rotate_webhook_secret(inst: Instance) -> str:
    secret = new_webhook_secret()
    inst.webhook_secret_hash = sha256_hex(secret)
    return secret


# ---------------------------------------------------------------- devices


def _validate_device(ctx: AppContext, db: Session, user: User, device: Device) -> None:
    if device.transport not in ctx.transports:
        raise bad_request("transport not configured", 422)
    credentials = {
        "unifiedpush": (device.endpoint, device.p256dh_enc, device.auth_enc),
        "ntfy": (device.ntfy_topic, device.ntfy_server, device.ntfy_token_enc),
        "apns": (device.apns_token_enc, device.apns_environment),
        "fcm": (device.fcm_token_enc,),
    }
    if any(any(values) for name, values in credentials.items() if name != device.transport):
        raise bad_request("fields do not match transport", 422)
    if device.transport == "unifiedpush":
        if not device.endpoint or not device.p256dh_enc or not device.auth_enc:
            raise bad_request("unifiedpush devices need endpoint, p256dh and auth", 422)
        parsed = urlparse(device.endpoint)
        if parsed.scheme not in ("http", "https") or not parsed.hostname:
            raise bad_request("endpoint must be an http(s) URL", 422)
    elif device.transport == "apns":
        device.apns_environment = device.apns_environment or "production"
        if not device.apns_token_enc:
            raise bad_request("APNs devices need a device token (apns_token)", 422)
    elif device.transport == "fcm":
        if not device.fcm_token_enc:
            raise bad_request("FCM devices need a registration token (fcm_token)", 422)
    else:
        if not device.ntfy_topic or not _TOPIC.match(device.ntfy_topic):
            raise bad_request("ntfy_topic must be 1-64 characters of [-_A-Za-z0-9]", 422)
    if bool(device.quiet_start) != bool(device.quiet_end):
        raise bad_request("quiet_start and quiet_end must be set together", 422)
    if not valid_timezone(device.quiet_tz):
        raise bad_request(f"unknown time zone: {device.quiet_tz}", 422)
    owned = set(db.scalars(select(Instance.id).where(Instance.owner_id == user.id)).all())
    if unknown := set(device.instance_ids) - owned:
        raise bad_request(f"unknown instance ids: {', '.join(sorted(unknown))}", 422)


def _check_keys(ctx: AppContext, p256dh: str | None, auth: str | None) -> None:
    try:
        if p256dh is not None:
            raw = b64url_decode(p256dh)
            if len(raw) != 65 or raw[0] != 4:
                raise ValueError
        if auth is not None and len(b64url_decode(auth)) != 16:
            raise ValueError
    except Exception as exc:  # noqa: BLE001
        raise bad_request(
            "p256dh must be a 65 byte uncompressed P-256 key and auth 16 bytes (base64url)", 422
        ) from exc


def create_device(db: Session, ctx: AppContext, user: User, data: schemas.DeviceIn) -> Device:
    _check_keys(ctx, data.p256dh, data.auth)
    device = Device(
        user_id=user.id,
        name=data.name,
        platform=data.platform,
        transport=data.transport,
        endpoint=data.endpoint,
        p256dh_enc=ctx.crypto.encrypt(data.p256dh) if data.p256dh else None,
        auth_enc=ctx.crypto.encrypt(data.auth) if data.auth else None,
        ntfy_server=data.ntfy_server,
        ntfy_topic=data.ntfy_topic,
        ntfy_token_enc=ctx.crypto.encrypt(data.ntfy_token) if data.ntfy_token else None,
        apns_token_enc=ctx.crypto.encrypt(data.apns_token) if data.apns_token else None,
        apns_environment=data.apns_environment,
        fcm_token_enc=ctx.crypto.encrypt(data.fcm_token) if data.fcm_token else None,
        instance_ids=data.instance_ids,
        privacy=data.privacy,
        quiet_start=data.quiet_start,
        quiet_end=data.quiet_end,
        quiet_tz=data.quiet_tz,
        enabled=data.enabled,
    )
    _validate_device(ctx, db, user, device)
    db.add(device)
    db.flush()
    return device


def update_device(
    db: Session, ctx: AppContext, user: User, device: Device, data: schemas.DevicePatch
) -> None:
    fields = data.model_fields_set
    _check_keys(ctx, data.p256dh, data.auth)
    for attr in ("name", "privacy", "enabled", "quiet_tz", "instance_ids"):
        value = getattr(data, attr)
        if value is not None:
            setattr(device, attr, value)
    for attr in ("quiet_start", "quiet_end", "ntfy_server", "ntfy_topic", "apns_environment"):
        if attr in fields:
            setattr(device, attr, getattr(data, attr))
    if data.endpoint is not None and data.endpoint != device.endpoint:
        device.endpoint = data.endpoint
        device.endpoint_gone = False  # re-registration after the distributor issued a new endpoint
        device.failure_count = 0
    if data.p256dh is not None:
        device.p256dh_enc = ctx.crypto.encrypt(data.p256dh)
        device.endpoint_gone = False
    if data.auth is not None:
        device.auth_enc = ctx.crypto.encrypt(data.auth)
        device.endpoint_gone = False
    if "ntfy_token" in fields:
        device.ntfy_token_enc = ctx.crypto.encrypt(data.ntfy_token) if data.ntfy_token else None
    if data.apns_token is not None:
        device.apns_token_enc = ctx.crypto.encrypt(data.apns_token) if data.apns_token else None
        device.endpoint_gone = False
    if data.fcm_token is not None:
        device.fcm_token_enc = ctx.crypto.encrypt(data.fcm_token)
        device.endpoint_gone = False
    if data.apns_token or data.fcm_token:
        device.failure_count = 0
    _validate_device(ctx, db, user, device)


def device_out(device: Device) -> schemas.DeviceOut:
    return schemas.DeviceOut(
        id=device.id,
        name=device.name,
        platform=device.platform,
        transport=device.transport,
        endpoint_host=urlparse(device.endpoint).hostname if device.endpoint else None,
        endpoint_gone=device.endpoint_gone,
        ntfy_server=device.ntfy_server,
        ntfy_topic=device.ntfy_topic,
        has_ntfy_token=bool(device.ntfy_token_enc),
        has_apns=bool(device.apns_token_enc),
        has_fcm=bool(device.fcm_token_enc),
        apns_environment=device.apns_environment,
        instance_ids=device.instance_ids,
        privacy=device.privacy,
        quiet_start=device.quiet_start,
        quiet_end=device.quiet_end,
        quiet_tz=device.quiet_tz,
        enabled=device.enabled,
        last_success_at=device.last_success_at,
        failure_count=device.failure_count,
        created_at=device.created_at,
    )


# ---------------------------------------------------------------- rules


def _check_rule(db: Session, user: User, rule: Rule) -> None:
    allowed = {e.value for e in RULE_EVENT_TYPES}
    if bad := [t for t in rule.event_types if t not in allowed]:
        raise bad_request(f"unsupported event types for rules: {', '.join(bad)}", 422)
    if rule.instance_id:
        get_owned_instance(db, user, rule.instance_id)
    try:
        rule.conditions = validate_tree(rule.conditions)
    except ValueError as exc:
        raise bad_request(f"invalid conditions: {exc}", 422) from exc


def create_rule(db: Session, user: User, data: schemas.RuleIn) -> Rule:
    rule = Rule(user_id=user.id, **data.model_dump())
    _check_rule(db, user, rule)
    db.add(rule)
    db.flush()
    return rule


def update_rule(db: Session, user: User, rule: Rule, data: schemas.RulePatch) -> None:
    for key in data.model_fields_set:
        setattr(rule, key, getattr(data, key))
    _check_rule(db, user, rule)


# ---------------------------------------------------------------- reminders


def _check_reminder(db: Session, user: User, rem: Reminder, *, reset_schedule: bool) -> None:
    get_owned_instance(db, user, rem.instance_id)
    try:
        rem.config = validate_config(rem.kind, rem.config)
        rem.conditions = validate_tree(rem.conditions)
    except (ValueError, KeyError, TypeError) as exc:
        raise bad_request(f"invalid reminder: {exc}", 422) from exc
    if reset_schedule:
        rem.next_run_at = initial_next_run(rem.kind, rem.config)
        if rem.kind == "custom" and rem.next_run_at is None:
            raise bad_request("invalid reminder: the reminder time lies in the past", 422)
    if rem.kind == "custom":
        rem.repeat_hours = None


def create_reminder(db: Session, user: User, data: schemas.ReminderIn) -> Reminder:
    rem = Reminder(user_id=user.id, **data.model_dump())
    _check_reminder(db, user, rem, reset_schedule=True)
    db.add(rem)
    db.flush()
    return rem


def update_reminder(db: Session, user: User, rem: Reminder, data: schemas.ReminderPatch) -> None:
    fields = data.model_fields_set
    for key in fields:
        setattr(rem, key, getattr(data, key))
    _check_reminder(db, user, rem, reset_schedule="config" in fields or (data.enabled is True))
