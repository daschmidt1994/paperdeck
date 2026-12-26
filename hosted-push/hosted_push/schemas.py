"""Strict request and response models."""

from __future__ import annotations

from datetime import datetime
from typing import Annotated, Literal
from zoneinfo import ZoneInfo

from pydantic import (
    AwareDatetime,
    BaseModel,
    ConfigDict,
    Field,
    StrictBool,
    StrictInt,
    StringConstraints,
    field_validator,
    model_validator,
)

MAX_DOC_ID = 2**63 - 1

Nonce = Annotated[str, StringConstraints(pattern=r"^[A-Za-z0-9_-]{16,128}$")]
FcmToken = Annotated[str, StringConstraints(pattern=r"^[\x21-\x7e]{1,4096}$")]
Locale = Annotated[
    str, StringConstraints(pattern=r"^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8}){0,3}$", max_length=35)
]
Secret = Annotated[str, StringConstraints(min_length=16, max_length=128)]
Username = Annotated[str, StringConstraints(min_length=1, max_length=150)]
ReminderKey = Annotated[str, StringConstraints(pattern=r"^[A-Za-z0-9:._-]{1,120}$")]
ClockTime = Annotated[str, StringConstraints(pattern=r"^([01]\d|2[0-3]):[0-5]\d$")]
DocId = Annotated[StrictInt, Field(ge=1, le=MAX_DOC_ID)]


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid", hide_input_in_errors=True)


class Empty(Strict):
    pass


class ChallengeOut(BaseModel):
    nonce: str
    expires_at: datetime


class InstallationIn(Strict):
    nonce: Nonce
    integrity_token: Annotated[str, StringConstraints(max_length=12000)] | None = None
    platform: Literal["android"]
    fcm_token: FcmToken
    locale: Locale


class InstallationCreated(BaseModel):
    installation_id: str
    installation_secret: str


class InstallationPatch(Strict):
    fcm_token: FcmToken | None = None
    locale: Locale | None = None


class InstallationOut(BaseModel):
    id: str
    platform: str
    locale: str
    created_at: datetime
    last_seen_at: datetime
    instance_count: int


class InstanceCreated(BaseModel):
    instance_id: str
    webhook_secret: str
    webhook_url: str


class JoinIn(Strict):
    webhook_secret: Secret


class InstanceRef(BaseModel):
    instance_id: str


class SecretOut(BaseModel):
    webhook_secret: str


class QuietHours(Strict):
    start: ClockTime
    end: ClockTime
    tz: Annotated[str, StringConstraints(max_length=64)]

    @field_validator("tz")
    @classmethod
    def _zone(cls, value: str) -> str:
        try:
            ZoneInfo(value)
        except (KeyError, ValueError, OSError):
            raise ValueError("unknown time zone") from None
        return value

    @model_validator(mode="after")
    def _window(self) -> QuietHours:
        if self.start == self.end:
            raise ValueError("start and end must differ")
        return self


class SubscriptionIn(Strict):
    username: Username
    enabled: StrictBool
    quiet_hours: QuietHours | None = None


class SubscriptionOut(BaseModel):
    instance_id: str
    enabled: bool
    quiet_hours: QuietHours | None


class ReminderIn(Strict):
    key: ReminderKey
    fire_at: AwareDatetime
    doc_id: DocId | None = None

    @field_validator("fire_at")
    @classmethod
    def _plausible(cls, value: datetime) -> datetime:
        if not 2000 <= value.year <= 2200:  # also keeps the UTC conversion from overflowing
            raise ValueError("out of range")
        return value


class RemindersIn(Strict):
    reminders: list[ReminderIn] = Field(max_length=1000)

    @field_validator("reminders")
    @classmethod
    def _unique(cls, value: list[ReminderIn]) -> list[ReminderIn]:
        if len({r.key for r in value}) != len(value):
            raise ValueError("duplicate key")
        return value


class PendingOut(BaseModel):
    pending: int


class ReminderOut(BaseModel):
    key: str
    fire_at: datetime
    doc_id: int | None
    fired_at: datetime | None


class RemindersOut(BaseModel):
    reminders: list[ReminderOut]


class Accepted(BaseModel):
    status: Literal["accepted"] = "accepted"


class Status(BaseModel):
    status: str


class Error(BaseModel):
    detail: str
