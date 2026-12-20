"""Runtime configuration (environment variables, see ``.env.example``)."""

from __future__ import annotations

import ipaddress
from functools import cached_property
from pathlib import Path
from urllib.parse import urlparse

from pydantic import AliasChoices, Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="PAPERDECK_", extra="ignore", populate_by_name=True)

    data_dir: Path = Path("/data")
    database_url: str | None = Field(
        default=None,
        validation_alias=AliasChoices("DATABASE_URL", "PAPERDECK_DATABASE_URL", "database_url"),
    )
    secret_key: str | None = None
    admin_user: str = "admin"
    admin_password: str | None = None
    public_url: str | None = None
    log_level: str = "INFO"
    log_json: bool = True
    default_poll_seconds: int = Field(default=300, ge=15)
    ntfy_url: str | None = None
    ntfy_token: str | None = None
    update_repo: str = "daschmidt1994/PaperNext-Selfhosted"
    update_token: str | None = None
    update_check: bool = True
    trusted_proxies: str = ""
    session_cookie_secure: bool | None = None

    # --- APNs -----------------------------------------------------------------------
    apns_key_file: str | None = None  # path to .p8 key file
    apns_key: str | None = None       # inline PEM content
    apns_key_id: str | None = None
    apns_team_id: str | None = None
    apns_topic: str = "at.daschmidt.paperdeck"
    apns_environment: str = "production"  # production | sandbox

    # --- FCM ------------------------------------------------------------------------
    fcm_service_account_file: str | None = None
    fcm_service_account_json: str | None = None

    # Tunables that are not part of the documented minimum configuration.
    max_delivery_attempts: int = Field(default=8, ge=1)
    scheduler_seconds: int = Field(default=60, ge=5)
    unreachable_after_failures: int = Field(default=3, ge=1)
    snapshot_retention_days: int = Field(default=365, ge=7)
    event_retention_days: int = Field(default=365, ge=7)
    auto_migrate: bool = False
    start_background_loops: bool = True

    @property
    def effective_database_url(self) -> str:
        return self.database_url or f"sqlite:///{self.data_dir / 'paperdeck.db'}"

    @property
    def is_sqlite(self) -> bool:
        return self.effective_database_url.startswith("sqlite")

    @property
    def cookie_secure(self) -> bool:
        if self.session_cookie_secure is not None:
            return self.session_cookie_secure
        return bool(self.public_url and urlparse(self.public_url).scheme == "https")

    @cached_property
    def trusted_networks(self) -> list[ipaddress.IPv4Network | ipaddress.IPv6Network]:
        nets: list[ipaddress.IPv4Network | ipaddress.IPv6Network] = []
        for part in self.trusted_proxies.split(","):
            part = part.strip()
            if part:
                nets.append(ipaddress.ip_network(part, strict=False))
        return nets

    @property
    def public_base(self) -> str | None:
        return self.public_url.rstrip("/") if self.public_url else None


def get_settings() -> Settings:
    return Settings()
