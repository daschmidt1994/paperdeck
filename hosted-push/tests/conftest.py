import base64
import json
import logging
import os
from datetime import UTC, datetime, timedelta

import httpx
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

from hosted_push.config import Settings
from hosted_push.db import migrate
from hosted_push.main import create_app

PACKAGE = "at.daschmidt.paperdeck"


class Google:
    """In-process stand-in for the OAuth, FCM and Play Integrity endpoints."""

    def __init__(self) -> None:
        self.messages: list[dict] = []
        self.fcm_responses: list[httpx.Response] = []
        self.integrity_requests: list[tuple[str, dict]] = []
        self.integrity_response: httpx.Response | None = None

    def handler(self, request: httpx.Request) -> httpx.Response:
        host = request.url.host
        if host == "oauth2.googleapis.com":
            return httpx.Response(200, json={"access_token": "test-access", "expires_in": 3600})
        if host == "fcm.googleapis.com":
            self.messages.append(json.loads(request.content)["message"])
            return self.fcm_responses.pop(0) if self.fcm_responses else httpx.Response(200, json={})
        if host == "playintegrity.googleapis.com":
            self.integrity_requests.append((str(request.url), json.loads(request.content)))
            return self.integrity_response or httpx.Response(500)
        raise AssertionError(f"unexpected request to {host}")


class Clock:
    def __init__(self) -> None:
        self.value = datetime(2026, 6, 1, 12, 0, tzinfo=UTC)

    def __call__(self) -> datetime:
        return self.value

    def advance(self, **kwargs) -> None:
        self.value += timedelta(**kwargs)


@pytest.fixture(scope="session")
def service_account_file(tmp_path_factory):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    )
    path = tmp_path_factory.mktemp("sa") / "sa.json"
    path.write_text(
        json.dumps(
            {
                "type": "service_account",
                "project_id": "test-project",
                "private_key_id": "k1",
                "private_key": pem.decode(),
                "client_email": "svc@test-project.iam.gserviceaccount.com",
                "token_uri": "https://oauth2.googleapis.com/token",
            }
        )
    )
    return path


@pytest.fixture(autouse=True)
def clean_env(monkeypatch):
    for name in list(os.environ):
        if name.startswith("HP_"):
            monkeypatch.delenv(name)


@pytest.fixture
def make_settings(tmp_path, service_account_file):
    def build(**overrides) -> Settings:
        values = {
            "data_dir": tmp_path,
            "public_url": "https://push.example.com",
            "enc_key": base64.b64encode(os.urandom(32)).decode(),
            "fcm_service_account_file": service_account_file,
            "integrity_mode": "off",
            "registrations_per_hour": 1000,
        }
        return Settings(**{**values, **overrides})

    return build


class Harness:
    def __init__(self, app, client, google, clock) -> None:
        self.app, self.client, self.google, self.clock = app, client, google, clock
        self.ctx = app.state.ctx

    async def nonce(self) -> str:
        response = await self.client.post("/v1/installations/challenge")
        assert response.status_code == 200, response.text
        return response.json()["nonce"]

    async def device(self, fcm_token: str = "fcm-token-1") -> "Device":
        response = await self.client.post(
            "/v1/installations",
            json={
                "nonce": await self.nonce(),
                "integrity_token": None,
                "platform": "android",
                "fcm_token": fcm_token,
                "locale": "de",
            },
        )
        assert response.status_code == 201, response.text
        body = response.json()
        return Device(self, body["installation_id"], body["installation_secret"])

    async def hook(self, instance: dict, doc_id=1, user: str = "", secret: str | None = None, **kwargs):
        response = await self.client.post(
            f"/v1/hooks/{instance['instance_id']}",
            headers={"X-Paperdeck-Secret": secret or instance["webhook_secret"]},
            data={"doc_id": str(doc_id), "user": user},
            **kwargs,
        )
        await self.ctx.drain()
        return response


class Device:
    def __init__(self, harness: Harness, installation_id: str, secret: str) -> None:
        self.harness, self.id, self.secret = harness, installation_id, secret
        self.headers = {"Authorization": f"Bearer {installation_id}.{secret}"}

    async def request(self, method: str, path: str, **kwargs) -> httpx.Response:
        response = await self.harness.client.request(method, path, headers=self.headers, **kwargs)
        await self.harness.ctx.drain()
        return response

    async def instance(self) -> dict:
        response = await self.request("POST", "/v1/instances", json={})
        assert response.status_code == 201, response.text
        return response.json()

    async def join(self, instance: dict) -> httpx.Response:
        return await self.request(
            "POST",
            f"/v1/instances/{instance['instance_id']}/join",
            json={"webhook_secret": instance["webhook_secret"]},
        )

    async def subscribe(self, instance: dict, username: str = "alice", enabled=True, quiet=None):
        response = await self.request(
            "PUT",
            f"/v1/instances/{instance['instance_id']}/subscription",
            json={"username": username, "enabled": enabled, "quiet_hours": quiet},
        )
        assert response.status_code == 200, response.text
        return response


@pytest.fixture
async def make_harness(make_settings):
    opened = []

    async def build(**overrides) -> Harness:
        settings = make_settings(**overrides)
        migrate(settings.database_url)
        google, clock = Google(), Clock()
        outbound = httpx.AsyncClient(transport=httpx.MockTransport(google.handler))
        app = create_app(settings, http=outbound, background=False)
        app.state.ctx.now = clock

        async def no_sleep(_: float) -> None:
            return None

        app.state.ctx.fcm._sleep = no_sleep
        client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="https://push.example.com"
        )
        opened.extend([client, outbound])
        return Harness(app, client, google, clock)

    yield build
    for client in opened:
        await client.aclose()


@pytest.fixture
async def harness(make_harness) -> Harness:
    return await make_harness()


@pytest.fixture(autouse=True)
def capture_debug_logs(caplog):
    caplog.set_level(logging.DEBUG)
