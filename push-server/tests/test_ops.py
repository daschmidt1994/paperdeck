"""Migrations, health checks, loop supervision, security hygiene and the backup/restore CLI."""

from __future__ import annotations

import asyncio
import io
import json
import logging
import sqlite3
import tarfile
from pathlib import Path

import pytest
import respx
from alembic.autogenerate import compare_metadata
from alembic.migration import MigrationContext
from sqlalchemy import create_engine, inspect, select

from app import cli
from app.config import Settings
from app.loops import LoopInfo, Loops
from app.main import build_context, create_app
from app.migrate import upgrade
from app.models import Base, ErrorLog, Instance, User
from app.settings_io import export_settings, import_settings
from tests.conftest import make_instance, make_up_device
from tests.fake_paperless import FakePaperless

# ----------------------------------------------------------------------------- migrations


def test_alembic_upgrade_on_empty_sqlite_matches_models(tmp_path: Path):
    url = f"sqlite:///{tmp_path / 'fresh.db'}"
    upgrade(url)
    engine = create_engine(url)
    tables = set(inspect(engine).get_table_names())
    assert {"users", "instances", "devices", "rules", "reminders", "events", "deliveries"} <= tables
    assert "alembic_version" in tables
    with engine.connect() as conn:
        diff = compare_metadata(MigrationContext.configure(conn), Base.metadata)
    assert diff == [], f"models and migrations drifted apart: {diff}"
    upgrade(url)  # idempotent


def test_alembic_downgrade_to_base(tmp_path: Path):
    from alembic import command

    from app.migrate import alembic_config

    url = f"sqlite:///{tmp_path / 'down.db'}"
    upgrade(url)
    command.downgrade(alembic_config(url), "base")
    assert set(inspect(create_engine(url)).get_table_names()) <= {"alembic_version"}


def test_app_migrates_on_start(settings: Settings):
    from fastapi.testclient import TestClient

    with TestClient(create_app(settings)) as c:
        assert c.get("/healthz").status_code == 200
    assert (settings.data_dir / "paperdeck.db").exists()


# ----------------------------------------------------------------------------- health


def test_healthz_and_readyz_ok(client):
    assert client.get("/healthz").json()["status"] == "ok"
    resp = client.get("/readyz")
    assert resp.status_code == 200 and resp.json()["status"] == "ready"


def test_readyz_503_when_a_loop_died(client):
    client.app.state.loops.loops["poller"] = LoopInfo("poller", 5, 1800)  # never started: not alive
    resp = client.get("/readyz")
    assert resp.status_code == 503
    assert resp.json()["problems"] == ["loop:poller"] and resp.json()["loops"] == {"poller": False}
    assert client.get("/healthz").status_code == 200  # liveness is independent


def test_readyz_503_when_database_is_down(client, monkeypatch):
    def boom(*a, **k):
        raise RuntimeError("db down")

    monkeypatch.setattr(client.app.state.ctx.engine, "connect", boom)
    resp = client.get("/readyz")
    assert resp.status_code == 503 and "database" in resp.json()["problems"]


async def test_loop_survives_errors_including_failing_error_recording(ctx, monkeypatch):
    calls = 0

    async def flaky():
        nonlocal calls
        calls += 1
        raise ValueError("boom")

    def broken_report(*a, **k):
        raise RuntimeError("database is down too")

    monkeypatch.setattr(ctx, "report_error", broken_report)
    loops = Loops(ctx)
    loops.start("flaky", 0.01, flaky)
    await asyncio.sleep(0.15)
    assert calls >= 3 and loops.health() == {"flaky": True}
    await loops.stop()
    assert loops.health() == {"flaky": False}


async def test_loop_with_stale_heartbeat_is_unhealthy(ctx):
    started = asyncio.Event()

    async def hang():
        started.set()
        await asyncio.sleep(3600)

    loops = Loops(ctx)
    loops.start("hung", 1, hang, stale_after=0.05)
    await started.wait()
    await asyncio.sleep(0.1)
    assert loops.health() == {"hung": False}
    await loops.stop()


# ----------------------------------------------------------------------------- security

TOKEN = "paperless-token-123"


async def test_no_secrets_in_logs_or_error_log(client, auth, ctx, push_keys, caplog):
    caplog.set_level(logging.DEBUG)
    inst = make_instance(client, auth, extra_headers={"X-Proxy-Auth": "proxy-secret-456"})
    make_up_device(client, auth, push_keys)
    client.post(
        "/api/v1/devices", json={"name": "n", "transport": "ntfy", "ntfy_topic": "t-opic", "ntfy_token": "tk_ntfysecret"}, headers=auth
    )  # fmt: skip
    from app.sync import poll_instance

    with respx.mock(assert_all_called=False) as router:
        fake = FakePaperless(router)
        fake.down = True
        await poll_instance(ctx, inst["id"])
    ctx.report_error("test", f"request failed Authorization: Token {TOKEN} token={TOKEN} Bearer abc.def-ghi")
    with ctx.scope() as db:
        stored = " ".join(e.message for e in db.scalars(select(ErrorLog)).all())
    haystack = caplog.text + stored
    for secret in (TOKEN, "proxy-secret-456", "tk_ntfysecret", inst["webhook_secret"], "abc.def-ghi"):
        assert secret not in haystack, secret


def test_json_log_formatter_redacts_credentials():
    from app.logging_setup import JsonFormatter

    rec = logging.LogRecord("x", logging.ERROR, __file__, 1, "Authorization: Bearer abc123def456", None, None)
    assert "abc123def456" not in JsonFormatter().format(rec)


def test_export_never_contains_plaintext_secrets(client, auth, ctx, admin_id):
    inst = make_instance(client, auth, extra_headers={"X-Proxy-Auth": "proxy-secret-456"})
    with ctx.scope() as db:
        user = db.get(User, admin_id)
        plain = json.dumps(export_settings(db, ctx, user, None))
        sealed = json.dumps(export_settings(db, ctx, user, "correct horse battery"))
    for dump in (plain, sealed):
        for secret in (TOKEN, "proxy-secret-456", inst["webhook_secret"], ctx.settings.secret_key):
            assert secret not in dump
    assert json.loads(plain)["secrets"] is None and json.loads(sealed)["secrets"]["kdf"] == "scrypt"


def test_encrypted_export_round_trip_and_wrong_passphrase(client, auth, ctx, admin_id):
    make_instance(client, auth)
    with ctx.scope() as db:
        blob = json.dumps(export_settings(db, ctx, db.get(User, admin_id), "correct horse battery")).encode()
        db.delete(db.scalars(select(Instance)).one())
    with ctx.scope() as db:
        user = db.get(User, admin_id)
        with pytest.raises(Exception, match="passphrase"):
            import_settings(db, ctx, user, blob, "wrong")
        with pytest.raises(Exception, match="passphrase"):
            import_settings(db, ctx, user, blob, None)
        assert import_settings(db, ctx, user, blob, "correct horse battery")["instances"] == 1
    with ctx.scope() as db:
        inst = db.scalars(select(Instance)).one()
        assert ctx.crypto.decrypt(inst.token_enc) == TOKEN


def test_secrets_are_encrypted_at_rest(client, auth, ctx, push_keys, settings):
    make_instance(client, auth)
    make_up_device(client, auth, push_keys)
    raw = sqlite3.connect(settings.data_dir / "paperdeck.db")
    dump = "\n".join(raw.iterdump())
    raw.close()
    assert TOKEN not in dump and push_keys.auth not in dump
    assert "admin-password-1" not in dump and "argon2" in dump


def test_bad_webhook_and_api_credentials_rejected(client, auth):
    inst = make_instance(client, auth)
    url = f"/api/v1/hooks/paperless/{inst['id']}"
    for headers in ({}, {"X-Paperdeck-Secret": "whs_wrong"}, {"X-Paperdeck-Secret": ""}):
        assert client.post(url, json={"doc_id": 1}, headers=headers).status_code in (401, 403)
    assert client.get("/api/v1/me", headers={"Authorization": "Bearer nope"}).status_code == 401


def test_secret_key_and_admin_password_files_are_private(tmp_path: Path):
    from fastapi.testclient import TestClient

    s = Settings(
        data_dir=tmp_path / "d",
        start_background_loops=False,
        update_check=False,
        log_json=False,
        auto_migrate=True,
    )
    with TestClient(create_app(s)):
        pass
    for name in ("secret.key", "initial-admin-password.txt"):
        assert ((tmp_path / "d" / name).stat().st_mode & 0o777) == 0o600


# ----------------------------------------------------------------------------- backup / restore CLI


def cli_settings(tmp_path: Path, name: str = "data") -> Settings:
    return Settings(
        data_dir=tmp_path / name,
        admin_password="admin-password-1",
        auto_migrate=True,
        start_background_loops=False,
        update_check=False,
    )


def seeded_data_dir(tmp_path: Path) -> Settings:
    from fastapi.testclient import TestClient

    s = cli_settings(tmp_path)
    with TestClient(create_app(s), base_url="https://push.example.com") as c:
        from app import services

        ctx = c.app.state.ctx
        with ctx.scope() as db:
            _, tok = services.create_token(db, db.scalars(select(User)).first(), "t")
        make_instance(c, {"Authorization": f"Bearer {tok}"}, name="Backed up")
    return s


def test_backup_and_restore_round_trip(tmp_path: Path, capsys):
    s = seeded_data_dir(tmp_path)
    archive = tmp_path / "out" / "b.tar.gz"
    cli.backup(s, str(archive))
    assert (archive.stat().st_mode & 0o777) == 0o600
    with tarfile.open(archive) as tar:
        assert {"MANIFEST.json", "paperdeck.db", "secret.key"} <= set(tar.getnames())

    fresh = cli_settings(tmp_path, "restored")
    cli.restore(fresh, str(archive))
    assert (fresh.data_dir / "secret.key").read_bytes() == (s.data_dir / "secret.key").read_bytes()
    ctx = build_context(fresh)
    with ctx.scope() as db:
        inst = db.scalars(select(Instance)).one()
        assert inst.name == "Backed up" and ctx.crypto.decrypt(inst.token_enc) == TOKEN

    cli.restore(fresh, str(archive))  # restoring over an existing database keeps the old one aside
    assert list(fresh.data_dir.glob("paperdeck.db.pre-restore-*"))
    capsys.readouterr()


def test_backup_to_stdout_and_restore_from_stdin(tmp_path: Path, monkeypatch):
    s = seeded_data_dir(tmp_path)
    buf = io.BytesIO()

    class Out:
        buffer = buf

    monkeypatch.setattr("sys.stdout", Out())
    cli.backup(s, "-")
    monkeypatch.undo()
    assert buf.getvalue()[:2] == b"\x1f\x8b"
    monkeypatch.setattr("sys.stdin", type("In", (), {"buffer": io.BytesIO(buf.getvalue())})())
    fresh = cli_settings(tmp_path, "from-stdin")
    cli.restore(fresh, "-")
    assert (fresh.data_dir / "paperdeck.db").exists()


def test_restore_rejects_damaged_or_foreign_archives(tmp_path: Path):
    s = seeded_data_dir(tmp_path)
    good = tmp_path / "good.tar.gz"
    cli.backup(s, str(good))

    junk = tmp_path / "junk.tar.gz"
    junk.write_bytes(b"not an archive")
    empty = tmp_path / "empty.tar.gz"
    with tarfile.open(empty, "w:gz") as tar:
        data = b"{}"
        info = tarfile.TarInfo("MANIFEST.json")
        info.size = len(data)
        tar.addfile(info, io.BytesIO(data))
    tampered = tmp_path / "tampered.tar.gz"
    with tarfile.open(good) as src, tarfile.open(tampered, "w:gz") as dst:
        for m in src.getmembers():
            payload = src.extractfile(m).read()
            if m.name == "paperdeck.db":
                payload = payload[:-1] + bytes([payload[-1] ^ 0xFF])
            m.size = len(payload)
            dst.addfile(m, io.BytesIO(payload))

    target = cli_settings(tmp_path, "target")
    for bad, msg in (
        (junk, "not a valid"),
        (empty, "incomplete"),
        (tampered, "checksum"),
        (tmp_path / "missing", "not found"),
    ):
        with pytest.raises(cli.CliError, match=msg):
            cli.restore(target, str(bad))
    assert not (target.data_dir / "paperdeck.db").exists()  # nothing was touched


def test_cli_main_exit_codes_and_users(tmp_path: Path, monkeypatch, capsys):
    monkeypatch.setenv("PAPERDECK_DATA_DIR", str(tmp_path / "cli"))
    monkeypatch.setenv("PAPERDECK_SECRET_KEY", "k")
    assert cli.main(["restore", str(tmp_path / "nope.tar.gz")]) == 2
    assert cli.main(["migrate"]) == 0
    monkeypatch.setattr("sys.stdin", io.StringIO("a-long-password\n"))
    assert cli.main(["create-user", "alice", "--admin", "--password-stdin"]) == 0
    monkeypatch.setattr("sys.stdin", io.StringIO("another-password\n"))
    assert cli.main(["reset-password", "alice", "--password-stdin"]) == 0
    monkeypatch.setattr("sys.stdin", io.StringIO("x\n"))
    assert cli.main(["reset-password", "alice", "--password-stdin"]) == 2  # too short
    assert cli.main(["reset-password", "ghost", "--password-stdin"]) == 2
    assert cli.main(["rotate-webhook-secret", "ghost"]) == 2
    from app.security import verify_password

    ctx = build_context(Settings(data_dir=tmp_path / "cli", secret_key="k"))
    with ctx.scope() as db:
        alice = db.scalar(select(User).where(User.username == "alice"))
        assert alice.is_admin and verify_password("another-password", alice.password_hash)
    capsys.readouterr()


def test_cli_rotate_webhook_secret(client, auth, settings, monkeypatch, capsys):
    inst = make_instance(client, auth, name="Rot")
    monkeypatch.setenv("PAPERDECK_DATA_DIR", str(settings.data_dir))
    monkeypatch.setenv("PAPERDECK_SECRET_KEY", settings.secret_key)
    assert cli.main(["rotate-webhook-secret", "Rot"]) == 0
    new = capsys.readouterr().out.strip()
    assert new.startswith("whs_") and new != inst["webhook_secret"]
    ok = client.post(
        f"/api/v1/hooks/paperless/{inst['id']}", json={"doc_id": 1}, headers={"X-Paperdeck-Secret": inst["webhook_secret"]}
    )  # fmt: skip
    assert ok.status_code in (401, 403)


def test_backup_with_postgres_gives_a_hint(tmp_path: Path):
    s = Settings(data_dir=tmp_path, database_url="postgresql+psycopg://u:p@db/x")
    with pytest.raises(cli.CliError, match="pg_dump"):
        cli.backup(s, str(tmp_path / "x"))


def test_exported_openapi_file_is_current(settings: Settings):
    exported = Path(__file__).parents[2] / "docs/dev/push-server-openapi.json"
    current = create_app(settings).openapi()
    on_disk = json.loads(exported.read_text(encoding="utf-8"))
    assert on_disk == json.loads(json.dumps(current)), (
        "docs/dev/push-server-openapi.json is stale: run `uv run python ../scripts/export-openapi.py`"
    )
