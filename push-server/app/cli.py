"""Command line tools: ``python -m app.cli <command>`` (backup, restore, users, webhook secrets)."""

from __future__ import annotations

import argparse
import getpass
import hashlib
import io
import json
import os
import shutil
import sqlite3
import sys
import tarfile
import tempfile
import time
from datetime import UTC, datetime
from pathlib import Path

from sqlalchemy import select

from . import __version__
from .config import Settings, get_settings
from .main import build_context
from .migrate import upgrade
from .models import Instance, User
from .security import hash_password, new_webhook_secret, sha256_hex, write_private_file
from .services import create_user

FORMAT = "paperdeck-backup"
DB_NAME = "paperdeck.db"
KEY_NAME = "secret.key"


class CliError(Exception):
    pass


def _sqlite_path(settings: Settings) -> Path:
    url = settings.effective_database_url
    if not settings.is_sqlite:
        raise CliError(
            "backup/restore of the built-in archive only supports SQLite. For PostgreSQL use "
            "'pg_dump --format=custom -f paperdeck.dump <database>' and 'pg_restore --clean --if-exists -d <database> paperdeck.dump'; "
            "also keep a copy of PAPERDECK_SECRET_KEY."
        )
    return Path(url.removeprefix("sqlite:///"))


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _check_db(path: Path) -> None:
    conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    try:
        result = conn.execute("PRAGMA integrity_check").fetchone()
        if not result or result[0] != "ok":
            raise CliError(f"database integrity check failed: {result}")
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if "alembic_version" not in tables or "users" not in tables:
            raise CliError("the file is not a Paperdeck push-server database")
    finally:
        conn.close()


def backup(settings: Settings, target: str) -> None:
    db_path = _sqlite_path(settings)
    if not db_path.exists():
        raise CliError(f"database not found: {db_path}")
    with tempfile.TemporaryDirectory() as tmp:
        tmpdir = Path(tmp)
        copy = tmpdir / DB_NAME
        src = sqlite3.connect(db_path)
        dst = sqlite3.connect(copy)
        try:
            src.backup(dst)  # online backup API: consistent even while the server is writing
        finally:
            dst.close()
            src.close()
        _check_db(copy)
        files = {DB_NAME: copy}
        key = settings.data_dir / KEY_NAME
        if key.exists():
            files[KEY_NAME] = key
        manifest = {
            "format": FORMAT,
            "version": 1,
            "app_version": __version__,
            "created": datetime.now(UTC).isoformat(timespec="seconds"),
            "database": "sqlite",
            "sha256": {name: _sha256_file(path) for name, path in files.items()},
        }
        archive = tmpdir / "backup.tar.gz"
        with tarfile.open(archive, "w:gz") as tar:
            data = json.dumps(manifest, indent=2).encode()
            info = tarfile.TarInfo("MANIFEST.json")
            info.size, info.mtime, info.mode = len(data), int(time.time()), 0o600
            tar.addfile(info, io.BytesIO(data))
            for name, path in files.items():
                tar.add(path, arcname=name, filter=lambda ti: _normalise(ti))
        if target == "-":
            with archive.open("rb") as fh:
                shutil.copyfileobj(fh, sys.stdout.buffer)
            sys.stdout.buffer.flush()
        else:
            out = Path(target)
            out.parent.mkdir(parents=True, exist_ok=True)
            fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "wb") as fh, archive.open("rb") as src_fh:
                shutil.copyfileobj(src_fh, fh)
            print(f"backup written to {out} (contains secrets - keep it private)", file=sys.stderr)


def _normalise(ti: tarfile.TarInfo) -> tarfile.TarInfo:
    ti.uid = ti.gid = 0
    ti.uname = ti.gname = ""
    ti.mode = 0o600
    return ti


def verify_archive(source: Path, workdir: Path) -> dict:
    """Validate a backup archive and extract the known members into ``workdir``. Returns the manifest."""
    try:
        tar = tarfile.open(source, "r:gz")  # noqa: SIM115 - closed by the with-block below
    except (tarfile.TarError, OSError) as exc:
        raise CliError(f"not a valid backup archive: {exc}") from exc
    with tar:
        names = set(tar.getnames())
        if "MANIFEST.json" not in names or DB_NAME not in names:
            raise CliError("backup archive is incomplete (MANIFEST.json / paperdeck.db missing)")
        manifest = json.load(tar.extractfile("MANIFEST.json"))  # type: ignore[arg-type]
        if manifest.get("format") != FORMAT or manifest.get("version") != 1:
            raise CliError("unsupported backup format")
        for name in (DB_NAME, KEY_NAME):
            if name not in names:
                continue
            member = tar.extractfile(name)
            assert member is not None
            dest = workdir / name
            with dest.open("wb") as fh:
                shutil.copyfileobj(member, fh)
            if _sha256_file(dest) != manifest["sha256"].get(name):
                raise CliError(f"checksum mismatch for {name}; the backup is damaged")
    _check_db(workdir / DB_NAME)
    return manifest


def restore(settings: Settings, source: str) -> None:
    db_path = _sqlite_path(settings)
    with tempfile.TemporaryDirectory() as tmp:
        tmpdir = Path(tmp)
        if source == "-":
            archive = tmpdir / "in.tar.gz"
            with archive.open("wb") as fh:
                shutil.copyfileobj(sys.stdin.buffer, fh)
        else:
            archive = Path(source)
            if not archive.is_file():
                raise CliError(f"backup file not found: {source}")
        work = tmpdir / "x"
        work.mkdir()
        manifest = verify_archive(archive, work)
        stamp = datetime.now(UTC).strftime("%Y%m%dT%H%M%SZ")
        settings.data_dir.mkdir(parents=True, exist_ok=True)
        if db_path.exists():
            shutil.move(db_path, db_path.with_name(f"{db_path.name}.pre-restore-{stamp}"))
        for suffix in ("-wal", "-shm"):
            db_path.with_name(db_path.name + suffix).unlink(missing_ok=True)
        shutil.copyfile(work / DB_NAME, db_path)
        db_path.chmod(0o600)
        key_src = work / KEY_NAME
        if key_src.exists():
            if settings.secret_key:
                print(
                    "PAPERDECK_SECRET_KEY is set; the key file from the backup was not restored.",
                    file=sys.stderr,
                )
            else:
                key = settings.data_dir / KEY_NAME
                if key.exists() and key.read_bytes() != key_src.read_bytes():
                    shutil.copyfile(key, key.with_name(f"{KEY_NAME}.pre-restore-{stamp}"))
                write_private_file(key, key_src.read_bytes())
        print(
            f"restored backup created {manifest.get('created')} (app {manifest.get('app_version')})",
            file=sys.stderr,
        )
        print(f"previous database kept as {db_path.name}.pre-restore-{stamp}", file=sys.stderr)


def _password(args: argparse.Namespace) -> str:
    if args.password_stdin:
        return sys.stdin.readline().rstrip("\n")
    first = getpass.getpass("Password: ")
    if first != getpass.getpass("Repeat password: "):
        raise CliError("passwords do not match")
    return first


def cmd_create_user(settings: Settings, args: argparse.Namespace) -> None:
    upgrade(settings.effective_database_url)
    ctx = build_context(settings)
    with ctx.scope() as db:
        create_user(db, args.username, _password(args), is_admin=args.admin, locale=args.locale)
    print(f"user {args.username} created", file=sys.stderr)


def cmd_reset_password(settings: Settings, args: argparse.Namespace) -> None:
    ctx = build_context(settings)
    with ctx.scope() as db:
        user = db.scalar(select(User).where(User.username == args.username))
        if user is None:
            raise CliError(f"no such user: {args.username}")
        password = _password(args)
        if len(password) < 8:
            raise CliError("password must be at least 8 characters")
        user.password_hash = hash_password(password)
    print(f"password for {args.username} changed", file=sys.stderr)


def cmd_rotate_secret(settings: Settings, args: argparse.Namespace) -> None:
    ctx = build_context(settings)
    with ctx.scope() as db:
        inst = db.get(Instance, args.instance_id) or db.scalar(
            select(Instance).where(Instance.name == args.instance_id)
        )
        if inst is None:
            raise CliError(f"no such instance: {args.instance_id}")
        secret = new_webhook_secret()
        inst.webhook_secret_hash = sha256_hex(secret)
    print(secret)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="python -m app.cli", description="Paperdeck push server administration"
    )
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("backup", help="write a consistent backup archive (use '-' for stdout)")
    p.add_argument("file")
    p = sub.add_parser("restore", help="restore a backup archive (stop the server first; '-' reads stdin)")
    p.add_argument("file")
    p = sub.add_parser("create-user", help="create a user")
    p.add_argument("username")
    p.add_argument("--admin", action="store_true")
    p.add_argument("--locale", choices=["en", "de"], default="en")
    p.add_argument(
        "--password-stdin", action="store_true", help="read the password from the first line of stdin"
    )
    p = sub.add_parser("reset-password", help="set a new password for a user")
    p.add_argument("username")
    p.add_argument("--password-stdin", action="store_true")
    p = sub.add_parser(
        "rotate-webhook-secret", help="print a new webhook secret for an instance (id or name)"
    )
    p.add_argument("instance_id")
    sub.add_parser("migrate", help="apply database migrations")
    args = parser.parse_args(argv)

    settings = get_settings()
    if settings.is_sqlite and args.command != "restore":
        settings.data_dir.mkdir(parents=True, exist_ok=True)
    try:
        if args.command == "backup":
            backup(settings, args.file)
        elif args.command == "restore":
            restore(settings, args.file)
        elif args.command == "create-user":
            cmd_create_user(settings, args)
        elif args.command == "reset-password":
            cmd_reset_password(settings, args)
        elif args.command == "rotate-webhook-secret":
            cmd_rotate_secret(settings, args)
        elif args.command == "migrate":
            upgrade(settings.effective_database_url)
    except CliError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
