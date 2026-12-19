from __future__ import annotations

import base64
import os
from collections.abc import Iterator
from pathlib import Path

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient

from app import services
from app.config import Settings
from app.context import AppContext
from app.main import create_app
from app.models import User
from app.security import b64url

PAPERLESS = "https://paperless.example.com"


@pytest.fixture(autouse=True)
def _clean_env(monkeypatch: pytest.MonkeyPatch) -> None:
    for key in list(os.environ):
        if key.startswith("PAPERDECK_") or key == "DATABASE_URL":
            monkeypatch.delenv(key, raising=False)


@pytest.fixture
def settings(tmp_path: Path) -> Settings:
    return Settings(
        data_dir=tmp_path / "data",
        admin_password="admin-password-1",
        secret_key="test-secret-key",
        auto_migrate=True,
        start_background_loops=False,
        update_check=False,
        log_json=False,
        public_url="https://push.example.com",
    )


@pytest.fixture
def app(settings: Settings):
    return create_app(settings)


@pytest.fixture
def client(app) -> Iterator[TestClient]:
    with TestClient(app, base_url="https://push.example.com") as c:
        yield c


@pytest.fixture
def ctx(client: TestClient) -> AppContext:
    return client.app.state.ctx


@pytest.fixture
def admin_id(ctx: AppContext) -> str:
    from sqlalchemy import select

    with ctx.scope() as db:
        return db.scalar(select(User.id).where(User.username == "admin"))


@pytest.fixture
def token(ctx: AppContext, admin_id: str) -> str:
    with ctx.scope() as db:
        _, tok = services.create_token(db, db.get(User, admin_id), "test")
    return tok


@pytest.fixture
def auth(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


class PushKeys:
    """A WebPush receiver key pair, as a UnifiedPush connector would generate it."""

    def __init__(self) -> None:
        self.private = ec.generate_private_key(ec.SECP256R1())
        self.auth_secret = os.urandom(16)
        raw = self.private.public_key().public_bytes(
            serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint
        )
        self.p256dh = b64url(raw)
        self.auth = b64url(self.auth_secret)

    def decrypt(self, body: bytes) -> bytes:
        import http_ece

        return http_ece.decrypt(
            body, private_key=self.private, auth_secret=self.auth_secret, version="aes128gcm"
        )


@pytest.fixture
def push_keys() -> PushKeys:
    return PushKeys()


def make_instance(client: TestClient, auth: dict[str, str], name: str = "Main", **extra) -> dict:
    body = {"name": name, "base_url": PAPERLESS, "token": "paperless-token-123", **extra}
    resp = client.post("/api/v1/instances", json=body, headers=auth)
    assert resp.status_code == 201, resp.text
    return resp.json()


def make_up_device(client: TestClient, auth: dict[str, str], keys: PushKeys, **extra) -> dict:
    body = {
        "name": "Pixel",
        "transport": "unifiedpush",
        "endpoint": "https://push.example.net/up/abc123",
        "p256dh": keys.p256dh,
        "auth": keys.auth,
        **extra,
    }
    resp = client.post("/api/v1/devices", json=body, headers=auth)
    assert resp.status_code == 201, resp.text
    return resp.json()


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode()
