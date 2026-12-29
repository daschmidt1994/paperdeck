"""Admin web UI (server-rendered Jinja2, session cookie + CSRF token)."""

from __future__ import annotations

import json
import secrets
from datetime import timedelta
from pathlib import Path
from typing import Any
from urllib.parse import quote

import segno
from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile
from fastapi.responses import HTMLResponse, JSONResponse, RedirectResponse, Response
from fastapi.templating import Jinja2Templates
from markupsafe import Markup
from sqlalchemy import func, select
from sqlalchemy.orm import Session
from starlette.concurrency import run_in_threadpool

from . import __version__, schemas, services, settings_io
from .api import send_test, setup_workflow, test_instance_connection
from .context import AppContext
from .db import utcnow
from .deps import get_ctx, get_db
from .domain import DATE_REMINDER_EVENT_TYPES, PRIORITIES, RULE_EVENT_TYPES
from .models import (
    ApiToken,
    Delivery,
    Device,
    ErrorLog,
    Event,
    Instance,
    Reminder,
    Rule,
    User,
    WebSession,
)
from .paperless import Connection, PaperlessClient, PaperlessError, describe_error
from .ratelimit import client_ip
from .security import constant_time_equals, hash_password, sha256_hex, verify_password
from .settings_store import get_setting, push_defaults, set_setting
from .ui_i18n import DE
from .vapid import load_vapid, public_key_b64

router = APIRouter(include_in_schema=False)
templates = Jinja2Templates(directory=str(Path(__file__).parent / "templates"))
COOKIE = "pd_session"
LOGIN_CSRF_COOKIE = "pd_login_csrf"
SESSION_DAYS = 14
_DUMMY_HASH = hash_password("paperdeck-dummy-password")


class LoginRequired(Exception):
    pass


def login_required_handler(request: Request, exc: LoginRequired) -> Response:
    return RedirectResponse("/login", status_code=303)


# ---------------------------------------------------------------- session & helpers


class Auth:
    def __init__(self, user: User, session: WebSession) -> None:
        self.user, self.session = user, session


def require_auth(request: Request, db: Session = Depends(get_db)) -> Auth:
    cookie = request.cookies.get(COOKIE)
    if cookie:
        session = db.get(WebSession, sha256_hex(cookie))
        if session is not None and session.expires_at > utcnow():
            user = db.get(User, session.user_id)
            if user is not None:
                return Auth(user, session)
    raise LoginRequired


def require_admin(auth: Auth = Depends(require_auth)) -> Auth:
    if not auth.user.is_admin:
        raise HTTPException(403, "administrator rights required")
    return auth


def verify_csrf(
    request: Request, csrf_token: str = Form(default=""), auth: Auth = Depends(require_auth)
) -> Auth:
    supplied = csrf_token or request.headers.get("x-csrf-token", "")
    if not supplied or not constant_time_equals(supplied, auth.session.csrf_token):
        raise HTTPException(403, "invalid CSRF token")
    return auth


def verify_admin_csrf(auth: Auth = Depends(verify_csrf)) -> Auth:
    if not auth.user.is_admin:
        raise HTTPException(403, "administrator rights required")
    return auth


def locale_of(request: Request, user: User | None) -> str:
    if user is not None:
        return user.locale
    header = request.headers.get("accept-language", "")
    return "de" if header.lower().startswith("de") else "en"


def render(
    request: Request, name: str, auth: Auth | None = None, status_code: int = 200, **context: Any
) -> HTMLResponse:
    locale = locale_of(request, auth.user if auth else None)

    def t(text: str) -> str:
        return DE.get(text, text) if locale == "de" else text

    ctx: AppContext = request.app.state.ctx
    base = ctx.settings.public_base or str(request.base_url).rstrip("/")
    context |= {
        "t": t,
        "locale": locale,
        "user": auth.user if auth else None,
        "csrf": auth.session.csrf_token if auth else "",
        "version": __version__,
        "base_url": base,
        "page": name.removesuffix(".html"),
    }
    return templates.TemplateResponse(request, name, context, status_code=status_code)


def redirect(path: str, msg: str | None = None) -> RedirectResponse:
    if msg:
        path += ("&" if "?" in path else "?") + "msg=" + quote(msg)
    return RedirectResponse(path, status_code=303)


def flash(request: Request) -> str | None:
    return request.query_params.get("msg")


def qr_svg(data: str) -> Markup:
    return Markup(segno.make(data, error="m").svg_inline(scale=5, border=2, dark="#111", light="#fff"))  # noqa: S704


def _csv_ids(value: str) -> list[int]:
    return [int(x) for x in value.replace(" ", "").split(",") if x]


# ---------------------------------------------------------------- login / logout


@router.get("/login")
def login_page(request: Request):
    token = secrets.token_urlsafe(24)
    response = render(request, "login.html", None, token=token, error=request.query_params.get("error"))
    response.set_cookie(
        LOGIN_CSRF_COOKIE,
        token,
        httponly=True,
        samesite="strict",
        secure=request.app.state.ctx.settings.cookie_secure,
        max_age=900,
    )
    return response


@router.post("/login")
def login(
    request: Request,
    username: str = Form(...),
    password: str = Form(...),
    token: str = Form(default=""),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    cookie = request.cookies.get(LOGIN_CSRF_COOKIE, "")
    if not cookie or not constant_time_equals(cookie, token):
        raise HTTPException(403, "invalid CSRF token")
    wait = ctx.limiters.login.check(client_ip(request, ctx.settings.trusted_networks))
    if wait > 0:
        return render(
            request, "login.html", None, 429, token=token, error="Too many attempts. Try again later."
        )
    user = db.scalar(select(User).where(User.username == username.strip()))
    ok = verify_password(password, user.password_hash if user else _DUMMY_HASH)
    if not (user and ok):
        return render(request, "login.html", None, 401, token=token, error="Invalid username or password.")
    raw = secrets.token_urlsafe(32)
    db.add(
        WebSession(
            id=sha256_hex(raw),
            user_id=user.id,
            csrf_token=secrets.token_urlsafe(24),
            expires_at=utcnow() + timedelta(days=SESSION_DAYS),
        )
    )
    db.commit()
    response = redirect("/")
    response.set_cookie(
        COOKIE,
        raw,
        httponly=True,
        samesite="lax",
        secure=ctx.settings.cookie_secure,
        max_age=SESSION_DAYS * 86400,
    )
    response.delete_cookie(LOGIN_CSRF_COOKIE)
    return response


@router.post("/logout")
def logout(auth: Auth = Depends(verify_csrf), db: Session = Depends(get_db)):
    db.delete(db.get(WebSession, auth.session.id))
    db.commit()
    response = redirect("/login")
    response.delete_cookie(COOKIE)
    return response


@router.post("/me/locale")
def set_locale(locale: str = Form(...), auth: Auth = Depends(verify_csrf), db: Session = Depends(get_db)):
    auth.user.locale = "de" if locale == "de" else "en"
    db.commit()
    return redirect("/")


@router.post("/me/password")
def change_password(
    current: str = Form(...),
    new: str = Form(...),
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
):
    if not verify_password(current, auth.user.password_hash) or len(new) < 8:
        return redirect(
            "/tokens",
            "Password not changed: wrong current password or new password shorter than 8 characters.",
        )
    auth.user.password_hash = hash_password(new)
    db.commit()
    return redirect("/tokens", "Password changed.")


# ---------------------------------------------------------------- overview


@router.get("/")
def overview(
    request: Request,
    auth: Auth = Depends(require_auth),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    user = auth.user
    instances = db.scalars(select(Instance).where(Instance.owner_id == user.id).order_by(Instance.name)).all()
    devices = db.scalars(select(Device).where(Device.user_id == user.id)).all()
    recent = db.execute(
        select(Event, func.count(Delivery.id))
        .outerjoin(Delivery, Delivery.event_id == Event.id)
        .group_by(Event.id)
        .order_by(Event.created_at.desc())
        .limit(10)
    ).all()
    notices = []
    if not ctx.settings.public_url:
        notices.append(
            "PAPERDECK_PUBLIC_URL is not set: webhook URLs and pairing QR codes use the address of this request."
        )
    if (ctx.settings.data_dir / "initial-admin-password.txt").exists():
        notices.append(
            "The generated initial admin password is stored in initial-admin-password.txt in the data directory. Change it and delete the file."
        )
    return render(
        request,
        "overview.html",
        auth,
        instances=instances,
        devices=devices,
        recent=recent,
        notices=notices,
        loops=request.app.state.loops.health(),
        msg=flash(request),
    )


# ---------------------------------------------------------------- instances


def _owned_instance(db: Session, user: User, instance_id: str) -> Instance:
    return services.get_owned_instance(db, user, instance_id)


@router.get("/instances")
def instances_page(
    request: Request,
    auth: Auth = Depends(require_auth),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    rows = db.scalars(select(Instance).where(Instance.owner_id == auth.user.id).order_by(Instance.name)).all()
    return render(request, "instances.html", auth, instances=rows, msg=flash(request))


@router.post("/instances")
def instance_create(
    request: Request,
    name: str = Form(...),
    base_url: str = Form(...),
    token: str = Form(...),
    headers: str = Form(default=""),
    ca_pem: str = Form(default=""),
    verify_tls: str = Form(default=""),
    poll_interval: str = Form(default=""),
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    try:
        extra = _parse_headers(headers)
        data = schemas.InstanceIn(
            name=name,
            base_url=base_url,
            token=token.strip(),
            headers=extra or None,
            ca_pem=ca_pem.strip() or None,
            verify_tls=bool(verify_tls),
            poll_interval=int(poll_interval) if poll_interval.strip() else None,
        )
    except ValueError as exc:
        return redirect("/instances", f"Invalid input: {exc}")
    inst, secret = services.create_instance(db, ctx, auth.user, data)
    db.commit()
    return render(
        request,
        "secret.html",
        auth,
        instance=inst,
        secret=secret,
        url=services.webhook_url(ctx, inst.id, str(request.base_url)),
        what="instance",
    )


def _parse_headers(text: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in text.splitlines():
        if line.strip():
            if ":" not in line:
                raise ValueError("headers must be written as 'Name: value', one per line")
            key, value = line.split(":", 1)
            out[key.strip()] = value.strip()
    return out


@router.get("/instances/{instance_id}")
def instance_page(
    instance_id: str,
    request: Request,
    auth: Auth = Depends(require_auth),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    inst = _owned_instance(db, auth.user, instance_id)
    headers = ctx.crypto.decrypt_json(inst.headers_enc) if inst.headers_enc else {}
    return render(
        request,
        "instance.html",
        auth,
        inst=inst,
        header_names=sorted(headers),
        msg=flash(request),
        url=services.webhook_url(ctx, inst.id, str(request.base_url)),
        last_webhook=(inst.state or {}).get("last_webhook_at"),
    )


@router.post("/instances/{instance_id}")
def instance_update(
    instance_id: str,
    name: str = Form(...),
    base_url: str = Form(...),
    token: str = Form(default=""),
    headers: str = Form(default="__keep__"),
    ca_pem: str = Form(default=""),
    verify_tls: str = Form(default=""),
    poll_interval: str = Form(default=""),
    enabled: str = Form(default=""),
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    inst = _owned_instance(db, auth.user, instance_id)
    try:
        values: dict[str, Any] = {
            "name": name,
            "base_url": base_url,
            "ca_pem": ca_pem.strip() or None,
            "verify_tls": bool(verify_tls),
            "enabled": bool(enabled),
        }
        if token.strip():
            values["token"] = token.strip()
        if headers != "__keep__" and headers.strip():
            values["headers"] = _parse_headers(headers)
        if poll_interval.strip():
            values["poll_interval"] = int(poll_interval)
        services.update_instance(db, ctx, inst, schemas.InstancePatch(**values))
    except ValueError as exc:
        return redirect(f"/instances/{instance_id}", f"Invalid input: {exc}")
    db.commit()
    return redirect(f"/instances/{instance_id}", "Saved.")


@router.post("/instances/{instance_id}/delete")
def instance_delete(instance_id: str, auth: Auth = Depends(verify_csrf), db: Session = Depends(get_db)):
    db.delete(_owned_instance(db, auth.user, instance_id))
    db.commit()
    return redirect("/instances", "Instance deleted.")


@router.post("/instances/{instance_id}/test")
async def instance_test(
    instance_id: str, auth: Auth = Depends(verify_csrf), ctx: AppContext = Depends(get_ctx)
):
    result = await test_instance_connection(ctx, instance_id, auth.user.id)
    if result.ok:
        return redirect(
            f"/instances/{instance_id}",
            f"Connection OK (Paperless-ngx {result.version or '?'}, {result.document_count} documents, {result.latency_ms} ms).",
        )
    return redirect(f"/instances/{instance_id}", f"Connection failed: {result.error}")


@router.post("/instances/{instance_id}/workflow")
async def instance_workflow(
    instance_id: str,
    request: Request,
    auth: Auth = Depends(verify_csrf),
    ctx: AppContext = Depends(get_ctx),
    db: Session = Depends(get_db),
):
    try:
        result = await setup_workflow(
            ctx, instance_id, auth.user.id, schemas.WorkflowRequest(rotate_secret=True), str(request.base_url)
        )
    except HTTPException as exc:
        return redirect(f"/instances/{instance_id}", f"Workflow setup failed: {exc.detail}")
    inst = db.get(Instance, instance_id)
    return render(
        request,
        "secret.html",
        auth,
        instance=inst,
        secret=result.webhook_secret,
        url=result.webhook_url,
        what="workflow",
        created=result.created,
    )


@router.post("/instances/{instance_id}/rotate-secret")
def instance_rotate(
    instance_id: str,
    request: Request,
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    inst = _owned_instance(db, auth.user, instance_id)
    secret = services.rotate_webhook_secret(inst)
    db.commit()
    return render(
        request,
        "secret.html",
        auth,
        instance=inst,
        secret=secret,
        url=services.webhook_url(ctx, inst.id, str(request.base_url)),
        what="rotate",
    )


async def _fetch_list(client: PaperlessClient, path: str) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    async for page in client.pages(path, page_size=100, max_pages=30):
        out.extend(page)
    return out


@router.get("/instances/{instance_id}/meta.json")
async def instance_meta(
    instance_id: str, auth: Auth = Depends(require_auth), ctx: AppContext = Depends(get_ctx)
):
    """Tag/correspondent/type/path/custom-field names fetched live from Paperless for the rule editor."""

    def load() -> Connection:
        with ctx.scope() as db:
            return Connection.from_instance(_owned_instance(db, auth.user, instance_id), ctx.crypto)

    conn = await run_in_threadpool(load)
    try:
        async with PaperlessClient(conn, timeout=20.0) as client:
            data = {
                "tags": await _fetch_list(client, "/api/tags/"),
                "correspondents": await _fetch_list(client, "/api/correspondents/"),
                "document_types": await _fetch_list(client, "/api/document_types/"),
                "storage_paths": await _fetch_list(client, "/api/storage_paths/"),
                "custom_fields": await _fetch_list(client, "/api/custom_fields/"),
            }
    except PaperlessError as exc:
        return JSONResponse({"error": describe_error(exc)}, status_code=502)
    slim = {
        k: [
            {"id": i["id"], "name": i["name"], **({"data_type": i["data_type"]} if "data_type" in i else {})}
            for i in v
        ]
        for k, v in data.items()
    }
    return JSONResponse(slim)


# ---------------------------------------------------------------- push settings, devices, test


@router.get("/push")
def push_page(
    request: Request,
    auth: Auth = Depends(require_admin),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    defaults = push_defaults(ctx, db)
    return render(
        request,
        "push.html",
        auth,
        ntfy_url=get_setting(db, "default_ntfy_url") or "",
        env_ntfy_url=ctx.settings.ntfy_url,
        has_token=bool(defaults.ntfy_token),
        transports=ctx.transports,
        vapid=public_key_b64(load_vapid(ctx)),
        msg=flash(request),
    )


@router.post("/push")
def push_save(
    ntfy_url: str = Form(default=""),
    ntfy_token: str = Form(default=""),
    clear_token: str = Form(default=""),
    auth: Auth = Depends(verify_admin_csrf),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    url = ntfy_url.strip()
    if url:
        try:
            url = schemas._http_url(url)
        except ValueError as exc:
            return redirect("/push", f"Invalid ntfy URL: {exc}")
    set_setting(db, "default_ntfy_url", url or None)
    if clear_token:
        set_setting(db, "default_ntfy_token_enc", None)
    elif ntfy_token.strip():
        set_setting(db, "default_ntfy_token_enc", ctx.crypto.encrypt(ntfy_token.strip()))
    db.commit()
    return redirect("/push", "Saved.")


@router.get("/devices")
def devices_page(request: Request, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)):
    rows = db.scalars(select(Device).where(Device.user_id == auth.user.id).order_by(Device.name)).all()
    return render(request, "devices.html", auth, devices=rows, msg=flash(request))


@router.post("/devices/{device_id}/delete")
def device_delete(device_id: str, auth: Auth = Depends(verify_csrf), db: Session = Depends(get_db)):
    device = db.get(Device, device_id)
    if device is None or device.user_id != auth.user.id:
        raise services.not_found("device")
    db.delete(device)
    db.commit()
    return redirect("/devices", "Device removed.")


@router.post("/devices/{device_id}/test")
async def device_test(device_id: str, auth: Auth = Depends(verify_csrf), ctx: AppContext = Depends(get_ctx)):
    result = await send_test(ctx, device_id, auth.user.id)
    if result.status == "sent":
        return redirect("/devices", "Test notification delivered to the push service.")
    return redirect(
        "/devices", f"Test notification not delivered ({result.status}): {result.error or 'no details'}"
    )


# ---------------------------------------------------------------- rules


@router.get("/rules")
def rules_page(request: Request, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)):
    rules = db.scalars(select(Rule).where(Rule.user_id == auth.user.id).order_by(Rule.name)).all()
    names = {
        i.id: i.name for i in db.scalars(select(Instance).where(Instance.owner_id == auth.user.id)).all()
    }
    return render(request, "rules.html", auth, rules=rules, instance_names=names, msg=flash(request))


def _editor_context(db: Session, user: User) -> dict[str, Any]:
    return {
        "instances": db.scalars(
            select(Instance).where(Instance.owner_id == user.id).order_by(Instance.name)
        ).all(),
        "priorities": PRIORITIES,
    }


@router.get("/rules/new")
def rule_new(request: Request, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)):
    return render(
        request,
        "rule.html",
        auth,
        rule=None,
        event_types=[e.value for e in RULE_EVENT_TYPES],
        conditions_json="null",
        msg=flash(request),
        **_editor_context(db, auth.user),
    )


@router.get("/rules/{rule_id}")
def rule_edit(
    rule_id: str, request: Request, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)
):
    rule = db.get(Rule, rule_id)
    if rule is None or rule.user_id != auth.user.id:
        raise services.not_found("rule")
    return render(
        request,
        "rule.html",
        auth,
        rule=rule,
        event_types=[e.value for e in RULE_EVENT_TYPES],
        conditions_json=json.dumps(rule.conditions),
        msg=flash(request),
        **_editor_context(db, auth.user),
    )


@router.post("/rules")
def rule_save(
    rule_id: str = Form(default=""),
    name: str = Form(...),
    instance_id: str = Form(default=""),
    event_types: list[str] = Form(default=[]),
    priority: str = Form(default="default"),
    channel_id: str = Form(default=""),
    conditions: str = Form(default="null"),
    enabled: str = Form(default=""),
    bypass_quiet_hours: str = Form(default=""),
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
):
    try:
        values = {
            "name": name,
            "instance_id": instance_id or None,
            "event_types": event_types,
            "priority": priority,
            "channel_id": channel_id.strip() or None,
            "conditions": json.loads(conditions or "null"),
            "enabled": bool(enabled),
            "bypass_quiet_hours": bool(bypass_quiet_hours),
        }
        if rule_id:
            rule = db.get(Rule, rule_id)
            if rule is None or rule.user_id != auth.user.id:
                raise services.not_found("rule")
            services.update_rule(db, auth.user, rule, schemas.RulePatch(**values))
        else:
            services.create_rule(db, auth.user, schemas.RuleIn(**values))
    except (ValueError, HTTPException) as exc:
        detail = exc.detail if isinstance(exc, HTTPException) else str(exc)
        return redirect(f"/rules/{rule_id}" if rule_id else "/rules/new", f"Not saved: {detail}")
    db.commit()
    return redirect("/rules", "Saved.")


@router.post("/rules/{rule_id}/delete")
def rule_delete(rule_id: str, auth: Auth = Depends(verify_csrf), db: Session = Depends(get_db)):
    rule = db.get(Rule, rule_id)
    if rule is None or rule.user_id != auth.user.id:
        raise services.not_found("rule")
    db.delete(rule)
    db.commit()
    return redirect("/rules", "Rule deleted.")


# ---------------------------------------------------------------- reminders


@router.get("/reminders")
def reminders_page(request: Request, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)):
    rows = db.scalars(select(Reminder).where(Reminder.user_id == auth.user.id).order_by(Reminder.name)).all()
    names = {
        i.id: i.name for i in db.scalars(select(Instance).where(Instance.owner_id == auth.user.id)).all()
    }
    return render(request, "reminders.html", auth, reminders=rows, instance_names=names, msg=flash(request))


def _reminder_page(request: Request, auth: Auth, db: Session, rem: Reminder | None):
    return render(
        request,
        "reminder.html",
        auth,
        rem=rem,
        conditions_json=json.dumps(rem.conditions if rem else None),
        config_json=json.dumps(rem.config if rem else {}),
        date_events=[e.value for e in DATE_REMINDER_EVENT_TYPES],
        msg=flash(request),
        **_editor_context(db, auth.user),
    )


@router.get("/reminders/new")
def reminder_new(request: Request, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)):
    return _reminder_page(request, auth, db, None)


@router.get("/reminders/{reminder_id}")
def reminder_edit(
    reminder_id: str, request: Request, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)
):
    rem = db.get(Reminder, reminder_id)
    if rem is None or rem.user_id != auth.user.id:
        raise services.not_found("reminder")
    return _reminder_page(request, auth, db, rem)


@router.post("/reminders")
def reminder_save(
    reminder_id: str = Form(default=""),
    name: str = Form(...),
    instance_id: str = Form(default=""),
    kind: str = Form(default=""),
    priority: str = Form(default="default"),
    repeat_hours: str = Form(default=""),
    enabled: str = Form(default=""),
    conditions: str = Form(default="null"),
    tz: str = Form(default="UTC"),
    time_of_day: str = Form(default="08:00"),
    field_id: str = Form(default=""),
    offset_days: str = Form(default="0"),
    direction: str = Form(default="before"),
    event_type: str = Form(default=""),
    days: str = Form(default="14"),
    at: str = Form(default=""),
    freq: str = Form(default="once"),
    weekday: str = Form(default="0"),
    day: str = Form(default="1"),
    month: str = Form(default="1"),
    doc_id: str = Form(default=""),
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
):
    try:
        if kind == "custom_field_date":
            config: dict[str, Any] = {
                "field_id": int(field_id),
                "offset_days": int(offset_days),
                "direction": direction,
                "tz": tz,
                "time": time_of_day,
            }
            if event_type:
                config["event_type"] = event_type
        elif kind == "inbox_age":
            config = {"days": int(days), "tz": tz, "time": time_of_day}
        else:
            config = {"tz": tz}
            if freq == "once":
                config["at"] = at
            else:
                config["recurrence"] = {
                    "freq": freq,
                    "time": time_of_day,
                    "weekday": int(weekday),
                    "day": int(day),
                    "month": int(month),
                }
            if doc_id.strip():
                config["doc_id"] = int(doc_id)
        common = {
            "name": name,
            "priority": priority,
            "conditions": json.loads(conditions or "null"),
            "enabled": bool(enabled),
            "repeat_hours": int(repeat_hours) if repeat_hours.strip() else None,
        }
        if reminder_id:
            rem = db.get(Reminder, reminder_id)
            if rem is None or rem.user_id != auth.user.id:
                raise services.not_found("reminder")
            services.update_reminder(db, auth.user, rem, schemas.ReminderPatch(config=config, **common))
        else:
            services.create_reminder(
                db, auth.user, schemas.ReminderIn(instance_id=instance_id, kind=kind, config=config, **common)
            )  # type: ignore[arg-type]
    except (ValueError, HTTPException) as exc:
        detail = exc.detail if isinstance(exc, HTTPException) else str(exc)
        return redirect(
            f"/reminders/{reminder_id}" if reminder_id else "/reminders/new", f"Not saved: {detail}"
        )
    db.commit()
    return redirect("/reminders", "Saved.")


@router.post("/reminders/{reminder_id}/delete")
def reminder_delete(reminder_id: str, auth: Auth = Depends(verify_csrf), db: Session = Depends(get_db)):
    rem = db.get(Reminder, reminder_id)
    if rem is None or rem.user_id != auth.user.id:
        raise services.not_found("reminder")
    db.delete(rem)
    db.commit()
    return redirect("/reminders", "Reminder deleted.")


# ---------------------------------------------------------------- history, errors


@router.get("/events")
def events_page(
    request: Request, page: int = 1, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)
):
    size = 50
    rows = db.execute(
        select(Delivery, Event, Device)
        .join(Event, Event.id == Delivery.event_id)
        .join(Device, Device.id == Delivery.device_id)
        .where(Device.user_id == auth.user.id)
        .order_by(Delivery.created_at.desc(), Delivery.id.desc())
        .offset((max(page, 1) - 1) * size)
        .limit(size + 1)
    ).all()
    return render(request, "events.html", auth, rows=rows[:size], more=len(rows) > size, pageno=max(page, 1))


@router.get("/errors")
def errors_page(request: Request, auth: Auth = Depends(require_admin), db: Session = Depends(get_db)):
    rows = db.scalars(select(ErrorLog).order_by(ErrorLog.time.desc()).limit(200)).all()
    return render(request, "errors.html", auth, rows=rows)


# ---------------------------------------------------------------- users & tokens


@router.get("/tokens")
def tokens_page(request: Request, auth: Auth = Depends(require_auth), db: Session = Depends(get_db)):
    rows = db.scalars(
        select(ApiToken)
        .where(ApiToken.user_id == auth.user.id, ApiToken.revoked.is_(False))
        .order_by(ApiToken.created_at)
    ).all()
    return render(request, "tokens.html", auth, tokens=rows, msg=flash(request))


@router.post("/tokens")
def token_create(
    request: Request,
    name: str = Form(...),
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    if ctx.limiters.token.check(f"{auth.user.id}:ui") > 0:
        raise HTTPException(429, "too many token requests")
    row, token = services.create_token(db, auth.user, name.strip()[:100] or "Android app")
    db.commit()
    base = ctx.settings.public_base or str(request.base_url).rstrip("/")
    pairing = f"paperdeck://push-pair?url={quote(base, safe='')}&token={quote(token, safe='')}"
    return render(
        request, "pair.html", auth, token=token, pairing=pairing, qr=qr_svg(pairing), token_name=row.name
    )


@router.post("/tokens/{token_id}/revoke")
def token_revoke(token_id: str, auth: Auth = Depends(verify_csrf), db: Session = Depends(get_db)):
    row = db.get(ApiToken, token_id)
    if row is None or row.user_id != auth.user.id:
        raise services.not_found("token")
    row.revoked = True
    db.commit()
    return redirect("/tokens", "Token revoked.")


@router.get("/users")
def users_page(request: Request, auth: Auth = Depends(require_admin), db: Session = Depends(get_db)):
    return render(
        request,
        "users.html",
        auth,
        users=db.scalars(select(User).order_by(User.username)).all(),
        msg=flash(request),
    )


@router.post("/users")
def user_create(
    username: str = Form(...),
    password: str = Form(...),
    is_admin: str = Form(default=""),
    locale: str = Form(default="en"),
    auth: Auth = Depends(verify_admin_csrf),
    db: Session = Depends(get_db),
):
    try:
        services.create_user(
            db, username, password, is_admin=bool(is_admin), locale="de" if locale == "de" else "en"
        )
    except HTTPException as exc:
        return redirect("/users", f"Not created: {exc.detail}")
    db.commit()
    return redirect("/users", "User created.")


@router.post("/users/{user_id}/delete")
def user_delete(user_id: str, auth: Auth = Depends(verify_admin_csrf), db: Session = Depends(get_db)):
    target = db.get(User, user_id)
    if target is None:
        raise services.not_found("user")
    if target.id == auth.user.id:
        return redirect("/users", "You cannot delete yourself.")
    db.delete(target)
    db.commit()
    return redirect("/users", "User deleted.")


@router.post("/users/{user_id}/password")
def user_password(
    user_id: str,
    password: str = Form(...),
    auth: Auth = Depends(verify_admin_csrf),
    db: Session = Depends(get_db),
):
    target = db.get(User, user_id)
    if target is None:
        raise services.not_found("user")
    if len(password) < 8:
        return redirect("/users", "Password must be at least 8 characters.")
    target.password_hash = hash_password(password)
    for s in db.scalars(select(WebSession).where(WebSession.user_id == target.id)).all():
        db.delete(s)
    db.commit()
    return redirect("/users", "Password changed; the user was signed out.")


# ---------------------------------------------------------------- settings export / import


@router.get("/settings")
def settings_page(request: Request, auth: Auth = Depends(require_auth)):
    return render(request, "settings.html", auth, msg=flash(request))


@router.post("/settings/export")
def settings_export(
    passphrase: str = Form(default=""),
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    doc = settings_io.export_settings(db, ctx, auth.user, passphrase or None)
    return Response(
        json.dumps(doc, indent=2),
        media_type="application/json",
        headers={"Content-Disposition": 'attachment; filename="paperdeck-push-settings.json"'},
    )


@router.post("/settings/import")
def settings_import(
    file: UploadFile = File(...),
    passphrase: str = Form(default=""),
    auth: Auth = Depends(verify_csrf),
    db: Session = Depends(get_db),
    ctx: AppContext = Depends(get_ctx),
):
    raw = file.file.read(2_000_000)
    try:
        counts = settings_io.import_settings(db, ctx, auth.user, raw, passphrase or None)
    except (settings_io.ImportError_, ValueError, KeyError) as exc:
        db.rollback()
        return redirect("/settings", f"Import failed: {exc}")
    db.commit()
    return redirect(
        "/settings",
        f"Imported {counts['instances']} instances, {counts['rules']} rules, {counts['reminders']} reminders.",
    )
