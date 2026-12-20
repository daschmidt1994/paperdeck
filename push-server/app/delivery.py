"""Delivery of notifications: UnifiedPush (WebPush aes128gcm + VAPID), ntfy, APNs and FCM, with retries."""

from __future__ import annotations

import asyncio
import contextlib
import json
import logging
import random
import time
from dataclasses import dataclass
from datetime import timedelta
from typing import Any
from urllib.parse import quote, urlparse

import httpx
from py_vapid import Vapid
from pywebpush import WebPusher
from sqlalchemy import select

from .apns import ApnsProvider
from .context import AppContext
from .db import utcnow
from .domain import NTFY_PRIORITY
from .fcm import FCMProvider
from .models import Delivery, Device, Event, Instance, User
from .paperless import Connection, PaperlessClient, PaperlessError
from .security import sanitize
from .settings_store import push_defaults
from .texts import HIDDEN, NTFY_TAGS, event_text
from .vapid import load_vapid

log = logging.getLogger("paperdeck.delivery")

LEASE_SECONDS = 120
MAX_BACKOFF_SECONDS = 6 * 3600
MAX_PAYLOAD_BYTES = 2048
_EXTRA_KEYS = {"tag": "tag", "reminder_id": "reminder", "release": "release", "component": "component"}


@dataclass
class Job:
    delivery_id: str
    event_id: str
    event_type: str
    instance_id: str | None
    doc_id: int | None
    extra: dict[str, Any]
    created_iso: str
    priority: str
    rule_id: str | None
    channel_id: str | None
    attempts: int
    device_id: str
    transport: str
    endpoint: str | None
    p256dh: str | None
    auth: str | None
    ntfy_server: str | None
    ntfy_topic: str | None
    ntfy_token: str | None
    apns_token: str | None
    apns_environment: str | None
    privacy: str
    locale: str
    conn: Connection | None


@dataclass
class Outcome:
    kind: str  # ok | retry | permanent | gone
    error: str | None = None
    retry_after: float | None = None


def build_payload(job: Job, title: str | None = None) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "v": 1,
        "id": job.event_id,
        "type": job.event_type,
        "prio": job.priority,
        "ts": job.created_iso,
    }
    if job.instance_id:
        payload["instance"] = job.instance_id
    if job.doc_id is not None:
        payload["doc"] = job.doc_id
    if job.rule_id:
        payload["rule"] = job.rule_id
    if job.channel_id:
        payload["ch"] = job.channel_id
    payload.update(job.extra)
    if title and job.privacy == "full":
        payload["title"] = title[:200]
    return payload


def _server_subject(ctx: AppContext) -> str:
    base = ctx.settings.public_base
    return base if base and base.startswith("https://") else "mailto:push@paperdeck.invalid"


def _origin(url: str) -> str:
    parsed = urlparse(url)
    return f"{parsed.scheme}://{parsed.netloc}"


async def send_unifiedpush(
    http: httpx.AsyncClient, ctx: AppContext, vapid: Vapid, job: Job, payload: dict[str, Any]
) -> Outcome:
    assert job.endpoint and job.p256dh and job.auth
    body = json.dumps(payload, separators=(",", ":")).encode()
    if len(body) > MAX_PAYLOAD_BYTES and "title" in payload:
        payload = {k: v for k, v in payload.items() if k != "title"}
        body = json.dumps(payload, separators=(",", ":")).encode()
    try:
        pusher = WebPusher({"endpoint": job.endpoint, "keys": {"p256dh": job.p256dh, "auth": job.auth}})
        encrypted = pusher.encode(body, "aes128gcm")["body"]
        claims = {
            "sub": _server_subject(ctx),
            "aud": _origin(job.endpoint),
            "exp": int(time.time()) + 12 * 3600,
        }
        headers = dict(vapid.sign(claims))
    except Exception as exc:  # noqa: BLE001 - malformed subscription keys
        return Outcome("permanent", f"cannot encrypt payload: {type(exc).__name__}")
    headers.update(
        {
            "Content-Encoding": "aes128gcm",
            "Content-Type": "application/octet-stream",
            "TTL": "86400",
            "Urgency": {"low": "low", "default": "normal", "high": "high", "urgent": "high"}[job.priority],
        }
    )
    try:
        resp = await http.post(job.endpoint, content=encrypted, headers=headers)
    except httpx.TransportError as exc:
        return Outcome("retry", f"push service unreachable ({type(exc).__name__})")
    return _classify(resp)


def _classify(resp: httpx.Response) -> Outcome:
    code = resp.status_code
    if 200 <= code < 300:
        return Outcome("ok")
    if code in (404, 410):
        return Outcome("gone", f"push endpoint gone (HTTP {code})")
    if code == 429 or code >= 500:
        retry_after = None
        with contextlib.suppress(ValueError):
            retry_after = float(resp.headers.get("retry-after", ""))
        return Outcome("retry", f"push service returned HTTP {code}", retry_after)
    return Outcome("permanent", f"push service rejected the message (HTTP {code})")


async def send_ntfy(
    http: httpx.AsyncClient, job: Job, server: str, token: str | None, title: str | None
) -> Outcome:
    assert job.ntfy_topic
    hidden = job.privacy == "hidden"
    lang = job.locale
    message = (
        HIDDEN["de" if lang.startswith("de") else "en"]
        if hidden
        else event_text(job.event_type, lang, title if job.privacy == "full" else None)
    )
    body: dict[str, Any] = {
        "topic": job.ntfy_topic,
        "title": "Paperdeck",
        "message": message,
        "priority": NTFY_PRIORITY[job.priority],
        "tags": [NTFY_TAGS.get(job.event_type, "bell")],
    }
    if not hidden and job.doc_id is not None:
        click = f"paperdeck://document/{job.doc_id}"
        if job.instance_id:
            click += f"?instance={quote(job.instance_id)}"
        body["click"] = click
    headers = {"Authorization": f"Bearer {token}"} if token else {}
    try:
        resp = await http.post(server.rstrip("/"), json=body, headers=headers)
    except httpx.TransportError as exc:
        return Outcome("retry", f"ntfy server unreachable ({type(exc).__name__})")
    outcome = _classify(resp)
    if outcome.kind == "gone":  # a 404 from the ntfy root means the URL is wrong, not that the device is gone
        return Outcome("permanent", f"ntfy server answered HTTP {resp.status_code}; check the server URL")
    return outcome


async def send_apns(
    http: httpx.AsyncClient, ctx: AppContext, provider: ApnsProvider, job: Job, payload: dict[str, Any]
) -> Outcome:
    assert job.apns_token
    # Build the full JSON string with populated id/ts
    full = dict(payload)
    full["id"] = job.event_id
    payload_str = json.dumps(full, separators=(",", ":"))

    return await provider.send(
        http, job.apns_token, payload_str,
        thread_id=job.event_id,
        apns_collapse_id=job.event_type,
    )


async def send_fcm(
    http: httpx.AsyncClient, provider: FCMProvider, job: Job, payload: dict[str, Any]
) -> Outcome:
    # Convert generic build_payload output into FCM message format
    meta: dict[str, str] = {}
    for k in ("type", "rule", "ch"):
        if k in payload:
            meta[k] = str(payload[k])
    if job.instance_id:
        meta["instance"] = job.instance_id
    if job.doc_id is not None:
        meta["doc"] = str(job.doc_id)
    meta["prio"] = payload.get("prio", "high")
    custom_data = {"meta": json.dumps(meta)}

    lang = "en"
    from .texts import HIDDEN, event_text
    text = HIDDEN["de"] if job.privacy == "hidden" else event_text(
        job.event_type, lang,
        title=payload.get("title") if job.privacy == "full" else None,
    )

    msg_payload: dict[str, Any] = {
        "message": {
            "token": "",
            "android": {
                "notification": {"title": "Paperdeck", "body": text},
                "data": custom_data,
            },
            "data": custom_data,
        }
    }
    return await provider.send(http, job.endpoint, msg_payload)


def _load_job(ctx: AppContext, delivery_id: str) -> Job | None:
    """Load everything needed for one attempt (decrypting secrets). Marks unusable deliveries suppressed."""
    with ctx.scope() as db:
        delivery = db.get(Delivery, delivery_id)
        if delivery is None or delivery.status != "pending":
            return None
        event = db.get(Event, delivery.event_id)
        device = db.get(Device, delivery.device_id)
        if (
            event is None
            or device is None
            or not device.enabled
            or (device.transport == "unifiedpush" and device.endpoint_gone)
        ):
            delivery.status = "suppressed"
            delivery.last_error = "device disabled or endpoint gone"
            return None
        user = db.get(User, device.user_id)
        defaults = push_defaults(ctx, db)
        crypto = ctx.crypto
        conn = None
        if device.privacy == "full" and event.doc_id is not None and event.instance_id:
            inst = db.get(Instance, event.instance_id)
            if inst is not None:
                conn = Connection.from_instance(inst, crypto)

        ntfy_server = device.ntfy_server or defaults.ntfy_url
        ntfy_token = crypto.decrypt(device.ntfy_token_enc) if device.ntfy_token_enc else defaults.ntfy_token
        apns_token = crypto.decrypt(device.apns_token_enc) if device.apns_token_enc else None
        apns_env = device.apns_environment

        return Job(
            delivery_id=delivery.id,
            event_id=event.id,
            event_type=event.type,
            instance_id=event.instance_id,
            doc_id=event.doc_id,
            extra={out: event.payload[src] for src, out in _EXTRA_KEYS.items() if src in event.payload},
            created_iso=event.created_at.isoformat(timespec="seconds"),
            priority=delivery.priority,
            rule_id=delivery.rule_id,
            channel_id=delivery.channel_id,
            attempts=delivery.attempts,
            device_id=device.id,
            transport=device.transport,
            endpoint=device.endpoint,
            p256dh=crypto.decrypt(device.p256dh_enc) if device.p256dh_enc else None,
            auth=crypto.decrypt(device.auth_enc) if device.auth_enc else None,
            ntfy_server=ntfy_server,
            ntfy_topic=device.ntfy_topic,
            ntfy_token=ntfy_token,
            apns_token=apns_token,
            apns_environment=apns_env,
            privacy=device.privacy,
            locale=user.locale if user else "en",
            conn=conn,
        )


def _record(ctx: AppContext, job: Job, outcome: Outcome) -> str:
    with ctx.scope() as db:
        delivery = db.get(Delivery, job.delivery_id)
        device = db.get(Device, job.device_id)
        if delivery is None:
            return "gone"
        delivery.attempts += 1
        now = utcnow()
        if outcome.kind == "ok":
            delivery.status, delivery.sent_at, delivery.last_error, delivery.next_attempt_at = (
                "sent",
                now,
                None,
                None,
            )
            if device:
                device.last_success_at, device.failure_count = now, 0
            return "sent"
        delivery.last_error = sanitize(outcome.error or outcome.kind, limit=480)
        if device:
            device.failure_count += 1
        if outcome.kind == "gone":
            delivery.status, delivery.next_attempt_at = "failed", None
            if device and job.transport in ("unifiedpush", "apns", "fcm"):
                device.endpoint_gone = True
            return "failed"
        if outcome.kind == "permanent" or delivery.attempts >= ctx.settings.max_delivery_attempts:
            delivery.status, delivery.next_attempt_at = "failed", None
            return "failed"
        delay = min(30 * 2 ** (delivery.attempts - 1), MAX_BACKOFF_SECONDS) * random.uniform(0.8, 1.2)
        if outcome.retry_after:
            delay = min(max(delay, outcome.retry_after), MAX_BACKOFF_SECONDS)
        delivery.status, delivery.next_attempt_at = "pending", now + timedelta(seconds=delay)
        return "pending"


async def _fetch_title(job: Job) -> str | None:
    if job.privacy != "full" or job.conn is None or job.doc_id is None:
        return None
    try:
        async with PaperlessClient(job.conn, timeout=8.0) as client:
            doc = await client.json(f"/api/documents/{job.doc_id}/", {"fields": "title"})
        return doc.get("title") if isinstance(doc, dict) else None
    except PaperlessError:
        return None  # the title is optional; deliver without it


async def deliver(
    ctx: AppContext, http: httpx.AsyncClient, delivery_id: str, vapid: Vapid | None = None
) -> str | None:
    """Attempt one delivery. Returns the resulting delivery status (None if nothing was pending)."""
    job = await asyncio.to_thread(_load_job, ctx, delivery_id)
    if job is None:
        return None
    title = await _fetch_title(job)
    payload = build_payload(job, title)

    if job.transport == "unifiedpush":
        outcome = await send_unifiedpush(
            http, ctx, vapid or await asyncio.to_thread(load_vapid, ctx), job, payload
        )
    elif job.ntfy_server:
        outcome = await send_ntfy(http, job, job.ntfy_server, job.ntfy_token, title)
    elif job.apns_token:
        apns_provider = await asyncio.to_thread(ApnsProvider.from_settings, ctx.settings)
        if job.apns_token:
            # Try to set key from settings file first
            if ctx.settings.apns_key_file:
                try:
                    apns_provider.set_key_from_file(ctx.settings.apns_key_file)
                except Exception:
                    pass
            elif ctx.settings.apns_key:
                try:
                    apns_provider.set_key(ctx.settings.apns_key)
                except Exception:
                    pass
        outcome = await send_apns(http, ctx, apns_provider, job, payload)
    elif job.endpoint and job.transport == "fcm":
        fcm_provider = await asyncio.to_thread(FCMProvider.from_settings, ctx.settings)
        outcome = await send_fcm(http, fcm_provider, job, payload)
    else:
        outcome = Outcome(
            "permanent", "no ntfy server configured (device, push settings or PAPERDECK_NTFY_URL)"
        )
    return await asyncio.to_thread(_record, ctx, job, outcome)


def _claim_due(ctx: AppContext, limit: int) -> list[str]:
    with ctx.scope() as db:
        now = utcnow()
        rows = db.scalars(
            select(Delivery)
            .where(Delivery.status == "pending", Delivery.next_attempt_at <= now)
            .order_by(Delivery.next_attempt_at)
            .limit(limit)
        ).all()
        for row in rows:  # lease: a crash mid-send re-delivers after LEASE_SECONDS instead of never
            row.next_attempt_at = now + timedelta(seconds=LEASE_SECONDS)
        return [r.id for r in rows]


async def delivery_tick(ctx: AppContext) -> int:
    ids = await asyncio.to_thread(_claim_due, ctx, 50)
    if not ids:
        return 0
    vapid = await asyncio.to_thread(load_vapid, ctx)
    sem = asyncio.Semaphore(8)
    async with httpx.AsyncClient(timeout=15.0, follow_redirects=False) as http:

        async def one(delivery_id: str) -> None:
            async with sem:
                try:
                    await deliver(ctx, http, delivery_id, vapid)
                except Exception as exc:  # noqa: BLE001
                    ctx.report_error("delivery", f"delivery crashed: {type(exc).__name__}: {exc}")

        await asyncio.gather(*(one(i) for i in ids))
    return len(ids)


async def deliver_now(ctx: AppContext, delivery_id: str) -> str | None:
    """Immediate attempt (used by the test-notification endpoints)."""
    async with httpx.AsyncClient(timeout=15.0, follow_redirects=False) as http:
        return await deliver(ctx, http, delivery_id)
