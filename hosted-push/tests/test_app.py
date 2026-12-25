import base64
import json
import logging
from pathlib import Path

import pytest
from alembic.autogenerate import compare_metadata
from alembic.runtime.migration import MigrationContext
from pydantic import ValidationError
from sqlalchemy import inspect, text
from starlette.requests import Request

from hosted_push.config import Settings
from hosted_push.db import make_engine, migrate
from hosted_push.fcm import is_dead_token
from hosted_push.logging_setup import sanitize
from hosted_push.models import Base
from hosted_push.openapi import schema
from hosted_push.ratelimit import RateLimiter, client_ip


def test_migration_upgrades_an_empty_database_to_the_model(tmp_path):
    url = f"sqlite:///{tmp_path / 'empty.sqlite3'}"
    migrate(url)
    migrate(url)  # idempotent
    engine = make_engine(url)
    with engine.connect() as connection:
        assert compare_metadata(MigrationContext.configure(connection), Base.metadata) == []
        assert connection.execute(text("PRAGMA journal_mode")).scalar() == "wal"
        assert connection.execute(text("PRAGMA foreign_keys")).scalar() == 1
    assert "installations" in inspect(engine).get_table_names()
    engine.dispose()


def test_config_fails_fast_without_leaking_values(make_settings, tmp_path):
    with pytest.raises(ValidationError):
        Settings()
    for overrides in (
        {"enc_key": "c2hvcnQtc2VjcmV0LXZhbHVl"},
        {"public_url": "http://push.example.com"},
        {"fcm_service_account_file": tmp_path / "missing.json"},
        {"trusted_proxies": "not-an-ip"},
    ):
        with pytest.raises(ValidationError) as error:
            make_settings(**overrides)
        assert "c2hvcnQtc2VjcmV0LXZhbHVl" not in str(error.value)
    key = base64.b64encode(b"k" * 32).decode()
    assert make_settings(enc_key=key).enc_key_bytes == b"k" * 32
    assert key not in repr(make_settings(enc_key=key))


async def test_health_headers_docs_and_cors(harness):
    for path in ("/healthz", "/readyz"):
        response = await harness.client.get(path)
        assert response.status_code == 200
        assert response.headers["x-content-type-options"] == "nosniff"
        assert response.headers["content-security-policy"].startswith("default-src 'none'")
    for path in ("/docs", "/openapi.json", "/redoc", "/metrics"):
        assert (await harness.client.get(path)).status_code == 404
    preflight = await harness.client.options(
        "/v1/installations", headers={"Origin": "https://evil.example.com"}
    )
    assert "access-control-allow-origin" not in preflight.headers
    broken = await harness.client.post(
        "/v1/installations", content=b"{", headers={"Content-Type": "application/json"}
    )
    assert broken.status_code == 400 and broken.json() == {"detail": "bad_request"}


async def test_docs_and_metrics_can_be_enabled(make_harness):
    h = await make_harness(enable_docs=True, metrics_token="metrics-token-for-test")
    assert (await h.client.get("/openapi.json")).status_code == 200
    assert (await h.client.get("/metrics")).status_code == 401
    response = await h.client.get("/metrics", headers={"Authorization": "Bearer metrics-token-for-test"})
    assert "hosted_push_installations 0" in response.text


async def test_unhandled_errors_do_not_leak(harness, caplog, monkeypatch):
    def explode():
        raise RuntimeError("secret-detail-in-exception")

    monkeypatch.setattr(harness.ctx, "now", explode)
    response = await harness.client.post("/v1/installations/challenge")
    assert response.status_code == 500 and response.json() == {"detail": "internal_error"}
    assert "secret-detail-in-exception" not in caplog.text


def test_client_ip_only_trusts_configured_proxies(make_settings):
    def request(peer, forwarded):
        headers = [(b"x-forwarded-for", forwarded.encode())]
        return Request({"type": "http", "client": (peer, 1), "headers": headers})

    trusted = make_settings(trusted_proxies="10.0.0.0/8").proxy_networks
    assert client_ip(request("203.0.113.9", "198.51.100.1"), trusted) == "203.0.113.9"
    assert client_ip(request("10.0.0.2", "1.2.3.4, 198.51.100.1"), trusted) == "198.51.100.1"
    assert client_ip(request("10.0.0.2", "garbage"), trusted) == "10.0.0.2"
    assert client_ip(request("10.0.0.2", "2001:db8:1:2:3:4:5:6"), trusted) == "2001:db8:1:2::"


def test_rate_limiter_refills_and_is_bounded():
    now = [0.0]
    limiter = RateLimiter(2, 60, clock=lambda: now[0], max_keys=3)
    assert limiter.check("a") == limiter.check("a") == 0
    assert limiter.check("a") == pytest.approx(30)
    now[0] = 30
    assert limiter.peek("a") == 0 and limiter.check("a") == 0
    for key in "bcde":
        limiter.check(key)
    assert len(limiter._buckets) == 3


def test_dead_token_classification():
    assert is_dead_token(404, {"status": "NOT_FOUND"})
    assert is_dead_token(404, {"details": [{"errorCode": "UNREGISTERED"}]})
    assert is_dead_token(
        400, {"status": "INVALID_ARGUMENT", "message": "The registration token is not a valid FCM token"}
    )
    assert not is_dead_token(400, {"status": "INVALID_ARGUMENT", "message": "Invalid data payload"})
    assert not is_dead_token(403, {"status": "PERMISSION_DENIED"})


def test_log_redaction():
    text_ = sanitize("Bearer abcdef123456 user=alice secret: hunter2 id 12345678-1234-1234-1234-123456789012")
    assert "abcdef123456" not in text_ and "alice" not in text_ and "hunter2" not in text_
    assert "12345678…" in text_
    logging.getLogger("hosted_push").debug(text_)


def test_committed_openapi_file_is_current():
    committed = Path(__file__).resolve().parents[2] / "docs" / "dev" / "hosted-push-openapi.json"
    assert json.loads(committed.read_text()) == schema()
