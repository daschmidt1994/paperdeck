"""Configuration, exclusively from HP_* environment variables. Invalid configuration aborts startup."""

from __future__ import annotations

import base64
import binascii
import ipaddress
from pathlib import Path
from typing import Literal
from urllib.parse import urlsplit

from pydantic import Field, SecretStr, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

LOCAL_HOSTS = {"localhost", "127.0.0.1", "::1"}


class Settings(BaseSettings):
    # hide_input_in_errors: a startup error must never print HP_ENC_KEY or other secrets.
    model_config = SettingsConfigDict(env_prefix="HP_", extra="ignore", hide_input_in_errors=True)

    data_dir: Path = Path("/data")
    public_url: str
    enc_key: SecretStr
    fcm_service_account_file: Path
    integrity_mode: Literal["play", "off"] = "play"
    integrity_package: str = Field("at.daschmidt.paperdeck", pattern=r"^[A-Za-z][A-Za-z0-9_.]+$")
    integrity_service_account_file: Path | None = None  # defaults to the FCM service account
    metrics_token: SecretStr | None = None
    trusted_proxies: str = ""  # comma separated IPs/CIDRs of reverse proxies
    enable_docs: bool = False
    log_level: Literal["DEBUG", "INFO", "WARNING", "ERROR"] = "INFO"

    max_installations_per_instance: int = Field(15, ge=1)
    max_instances_per_installation: int = Field(10, ge=1)
    max_pending_reminders: int = Field(200, ge=1, le=1000)
    webhook_rate_per_minute: int = Field(60, ge=1)
    webhook_max_body: int = Field(4096, ge=256)
    reminders_max_body: int = Field(65536, ge=1024)
    max_body: int = Field(16384, ge=1024)  # every other endpoint
    auth_failures_per_minute: int = Field(10, ge=1)
    registrations_per_hour: int = Field(20, ge=1)  # per client IP (challenges and registrations each)
    instance_creates_per_hour: int = Field(20, ge=1)  # per installation
    api_rate_per_minute: int = Field(120, ge=1)  # per installation
    test_pushes_per_minute: int = Field(5, ge=1)  # per installation
    fcm_concurrency: int = Field(20, ge=1, le=200)

    @field_validator("metrics_token", "integrity_service_account_file", mode="before")
    @classmethod
    def _empty_is_unset(cls, value: object) -> object:
        return None if value == "" else value

    @field_validator("public_url")
    @classmethod
    def _public_url(cls, value: str) -> str:
        parts = urlsplit(value)
        if not parts.hostname or parts.query or parts.fragment or parts.username:
            raise ValueError("HP_PUBLIC_URL must be a plain absolute URL")
        if parts.scheme != "https" and not (parts.scheme == "http" and parts.hostname in LOCAL_HOSTS):
            raise ValueError("HP_PUBLIC_URL must use https (http only for localhost)")
        return value.rstrip("/")

    @field_validator("enc_key")
    @classmethod
    def _enc_key(cls, value: SecretStr) -> SecretStr:
        try:
            raw = base64.b64decode(value.get_secret_value(), validate=True)
        except (binascii.Error, ValueError):
            raw = b""
        if len(raw) != 32:
            raise ValueError("HP_ENC_KEY must be 32 random bytes, base64 encoded")
        return value

    @model_validator(mode="after")
    def _files_and_proxies(self) -> Settings:
        if self.integrity_service_account_file is None:
            self.integrity_service_account_file = self.fcm_service_account_file
        if not self.fcm_service_account_file.is_file():
            raise ValueError("HP_FCM_SERVICE_ACCOUNT_FILE does not exist")
        if self.integrity_mode == "play" and not self.integrity_service_account_file.is_file():
            raise ValueError("HP_INTEGRITY_SERVICE_ACCOUNT_FILE does not exist")
        _ = self.proxy_networks  # raises on a malformed entry
        return self

    @property
    def proxy_networks(self) -> list[ipaddress.IPv4Network | ipaddress.IPv6Network]:
        return [
            ipaddress.ip_network(part.strip(), strict=False)
            for part in self.trusted_proxies.split(",")
            if part.strip()
        ]

    @property
    def enc_key_bytes(self) -> bytes:
        return base64.b64decode(self.enc_key.get_secret_value())

    @property
    def database_path(self) -> Path:
        return self.data_dir / "hosted-push.sqlite3"

    @property
    def database_url(self) -> str:
        return f"sqlite:///{self.database_path}"
