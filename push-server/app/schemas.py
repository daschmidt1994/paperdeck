"""Pydantic models of the REST API (``/api/v1``)."""

from __future__ import annotations

import re
from datetime import datetime
from typing import Any, Literal
from urllib.parse import urlparse

from pydantic import BaseModel, ConfigDict, Field, field_validator

_HEADER_NAME = re.compile(r"^[A-Za-z0-9-]{1,64}$")
_HHMM = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")
Priority = Literal["low", "default", "high", "urgent"]


def _http_url(value: str, *, allow_path: bool = True) -> str:
    value = value.strip().rstrip("/")
    parsed = urlparse(value)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise ValueError("must be an http:// or https:// URL")
    if parsed.query or parsed.fragment or parsed.username or parsed.password:
        raise ValueError("must not contain credentials, a query string or a fragment")
    if not allow_path and parsed.path:
        raise ValueError("must not contain a path")
    return value


class ORM(BaseModel):
    model_config = ConfigDict(from_attributes=True)


# ---------------------------------------------------------------- instances


class InstanceIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    base_url: str
    token: str = Field(min_length=1, max_length=500)
    headers: dict[str, str] | None = None
    ca_pem: str | None = Field(default=None, max_length=20000)
    verify_tls: bool = True
    poll_interval: int | None = Field(default=None, ge=15, le=86400)
    enabled: bool = True

    @field_validator("base_url")
    @classmethod
    def _url(cls, v: str) -> str:
        return _http_url(v)

    @field_validator("headers")
    @classmethod
    def _headers(cls, v: dict[str, str] | None) -> dict[str, str] | None:
        for name in v or {}:
            if not _HEADER_NAME.match(name):
                raise ValueError(f"invalid header name: {name}")
        return v


class InstancePatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    base_url: str | None = None
    token: str | None = Field(default=None, min_length=1, max_length=500)
    headers: dict[str, str] | None = None
    ca_pem: str | None = Field(default=None, max_length=20000)
    verify_tls: bool | None = None
    poll_interval: int | None = Field(default=None, ge=15, le=86400)
    enabled: bool | None = None

    @field_validator("base_url")
    @classmethod
    def _url(cls, v: str | None) -> str | None:
        return _http_url(v) if v is not None else None

    @field_validator("headers")
    @classmethod
    def _headers(cls, v: dict[str, str] | None) -> dict[str, str] | None:
        return InstanceIn._headers(v)  # type: ignore[arg-type]


class InstanceOut(BaseModel):
    id: str
    name: str
    base_url: str
    verify_tls: bool
    has_ca: bool
    header_names: list[str]
    poll_interval: int
    enabled: bool
    paperless_version: str | None
    api_version: int | None
    reachable: bool | None
    last_ok: datetime | None
    last_error: str | None
    last_webhook_at: str | None
    webhook_url: str
    created_at: datetime


class InstanceCreated(InstanceOut):
    webhook_secret: str = Field(
        description="Shown once. Put it into the Paperless workflow header X-Paperdeck-Secret."
    )


class InstanceTestResult(BaseModel):
    ok: bool
    version: str | None = None
    api_version: int | None = None
    document_count: int | None = None
    latency_ms: int | None = None
    error: str | None = None


class WorkflowRequest(BaseModel):
    webhook_secret: str | None = Field(
        default=None, description="Current plain secret; omit together with rotate_secret=false to fail"
    )
    rotate_secret: bool = False


class WorkflowResult(BaseModel):
    workflow_id: int
    created: bool
    secret_rotated: bool
    webhook_secret: str | None = Field(
        default=None, description="Only present when the secret was rotated; shown once"
    )
    webhook_url: str


# ---------------------------------------------------------------- devices


class DeviceBase(BaseModel):
    @field_validator("quiet_start", "quiet_end", check_fields=False)
    @classmethod
    def _hhmm(cls, v: str | None) -> str | None:
        if v is not None and not _HHMM.match(v):
            raise ValueError("must be HH:MM (24h)")
        return v


_APNS_ENV = Literal["production", "sandbox"]


class DeviceIn(DeviceBase):
    name: str = Field(min_length=1, max_length=100)
    platform: str = Field(default="android", max_length=20)
    transport: Literal["unifiedpush", "ntfy", "apns", "fcm"]
    endpoint: str | None = Field(default=None, max_length=2000)
    p256dh: str | None = Field(
        default=None, max_length=200, description="UnifiedPush pubKeySet.pubKey, base64url"
    )
    auth: str | None = Field(
        default=None, max_length=100, description="UnifiedPush pubKeySet.auth, base64url"
    )
    ntfy_server: str | None = None
    ntfy_topic: str | None = Field(default=None, max_length=64)
    ntfy_token: str | None = Field(default=None, max_length=200)
    apns_token: str | None = Field(
        default=None, max_length=500, description="APNs device token (hex)"
    )
    apns_environment: _APNS_ENV | None = "production"
    apns_key_file: str | None = None
    apns_key: str | None = Field(
        default=None, max_length=10000, description="APNs .p8 key content (PEM)"
    )
    fcm_service_account: str | None = Field(
        default=None, max_length=50000, description="FCM service account JSON"
    )
    instance_ids: list[str] = Field(default_factory=list, description="Empty = all of your instances")
    privacy: Literal["hidden", "minimal", "full"] = "minimal"
    quiet_start: str | None = None
    quiet_end: str | None = None
    quiet_tz: str = "UTC"
    enabled: bool = True

    @field_validator("ntfy_server")
    @classmethod
    def _server(cls, v: str | None) -> str | None:
        return _http_url(v) if v else None


class DevicePatch(DeviceBase):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    endpoint: str | None = Field(default=None, max_length=2000)
    p256dh: str | None = Field(default=None, max_length=200)
    auth: str | None = Field(default=None, max_length=100)
    ntfy_server: str | None = None
    ntfy_topic: str | None = Field(default=None, max_length=64)
    ntfy_token: str | None = Field(default=None, max_length=200)
    apns_token: str | None = Field(default=None, max_length=500)
    apns_environment: _APNS_ENV | None = None
    apns_key_file: str | None = None
    apns_key: str | None = Field(default=None, max_length=10000)
    fcm_service_account: str | None = Field(default=None, max_length=50000)
    instance_ids: list[str] | None = None
    privacy: Literal["hidden", "minimal", "full"] | None = None
    quiet_start: str | None = None
    quiet_end: str | None = None
    quiet_tz: str | None = None
    enabled: bool | None = None

    @field_validator("ntfy_server")
    @classmethod
    def _server(cls, v: str | None) -> str | None:
        return _http_url(v) if v else v


class DeviceOut(BaseModel):
    id: str
    name: str
    platform: str
    transport: str
    endpoint_host: str | None
    endpoint_gone: bool
    ntfy_server: str | None
    ntfy_topic: str | None
    has_ntfy_token: bool
    has_apns: bool
    has_fcm: bool
    instance_ids: list[str]
    privacy: str
    quiet_start: str | None
    quiet_end: str | None
    quiet_tz: str
    enabled: bool
    last_success_at: datetime | None
    failure_count: int
    created_at: datetime


class DeviceTestResult(BaseModel):
    event_id: str
    delivery_id: str | None
    status: str | None
    error: str | None = None


# ---------------------------------------------------------------- rules & reminders


class RuleIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    instance_id: str | None = None
    enabled: bool = True
    event_types: list[str] = Field(min_length=1)
    conditions: dict[str, Any] | None = None
    priority: Priority = "default"
    channel_id: str | None = Field(default=None, max_length=64)
    bypass_quiet_hours: bool = False


class RulePatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    instance_id: str | None = None
    enabled: bool | None = None
    event_types: list[str] | None = Field(default=None, min_length=1)
    conditions: dict[str, Any] | None = None
    priority: Priority | None = None
    channel_id: str | None = Field(default=None, max_length=64)
    bypass_quiet_hours: bool | None = None


class RuleOut(ORM):
    id: str
    name: str
    instance_id: str | None
    enabled: bool
    event_types: list[str]
    conditions: dict[str, Any] | None
    priority: str
    channel_id: str | None
    bypass_quiet_hours: bool
    created_at: datetime


class ReminderIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    instance_id: str
    kind: Literal["custom_field_date", "inbox_age", "custom"]
    config: dict[str, Any]
    conditions: dict[str, Any] | None = None
    priority: Priority = "default"
    repeat_hours: int | None = Field(default=None, ge=1, le=24 * 365)
    enabled: bool = True


class ReminderPatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    config: dict[str, Any] | None = None
    conditions: dict[str, Any] | None = None
    priority: Priority | None = None
    repeat_hours: int | None = Field(default=None, ge=1, le=24 * 365)
    enabled: bool | None = None


class ReminderOut(ORM):
    id: str
    name: str
    instance_id: str
    kind: str
    config: dict[str, Any]
    conditions: dict[str, Any] | None
    priority: str
    repeat_hours: int | None
    enabled: bool
    last_fired_at: datetime | None
    next_run_at: datetime | None
    last_error: str | None
    created_at: datetime


# ---------------------------------------------------------------- events, tokens, misc


class EventItem(BaseModel):
    id: str = Field(description="Event id (use with POST /events/{id}/read)")
    delivery_id: str
    device_id: str
    type: str
    instance: str | None
    doc: int | None
    prio: str
    ts: datetime
    status: str
    read: bool
    rule: str | None = None


class EventPage(BaseModel):
    items: list[EventItem]
    next_cursor: str | None


class ReadAllRequest(BaseModel):
    device: str | None = None


class TokenIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)


class TokenOut(ORM):
    id: str
    name: str
    prefix: str
    created_at: datetime
    last_used_at: datetime | None
    revoked: bool


class TokenCreated(TokenOut):
    token: str = Field(description="Shown once")


class MeOut(BaseModel):
    id: str
    username: str
    is_admin: bool
    locale: str


class VapidOut(BaseModel):
    public_key: str = Field(
        description="URL-safe base64 of the uncompressed P-256 point (applicationServerKey)"
    )


class StatusOut(BaseModel):
    version: str
    time: datetime
    instances: list[dict[str, Any]]
    devices: int
    loops: dict[str, bool]
    transports: list[str]  # available transport types for this server
