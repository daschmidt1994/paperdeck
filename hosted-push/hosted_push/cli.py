"""Operator commands: python -m hosted_push.cli <command>."""

from __future__ import annotations

import argparse
import sys

from sqlalchemy import select

from .config import Settings
from .context import Context
from .db import make_engine, make_sessions, migrate
from .models import Installation, Instance
from .scheduler import purge
from .stats import collect

MIN_PREFIX = 8


def _find(db, model, identifier: str):
    """Look up by full id or by the unique prefix (8+ characters) that appears in the logs."""
    if len(identifier) < MIN_PREFIX:
        sys.exit(f"Give at least {MIN_PREFIX} characters of the id.")
    rows = db.scalars(select(model).where(model.id.startswith(identifier, autoescape=True)).limit(2)).all()
    if len(rows) != 1:
        sys.exit("Ambiguous id prefix." if rows else "Not found.")
    return rows[0]


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(prog="python -m hosted_push.cli")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("migrate", help="apply database migrations")
    commands.add_parser("stats", help="show aggregate counts")
    commands.add_parser("purge", help="apply the retention rules now")
    for name, text in (
        ("block-instance", "refuse webhooks and pushes of an instance"),
        ("unblock-instance", "allow a blocked instance again"),
        ("delete-installation", "delete an installation and its data"),
    ):
        commands.add_parser(name, help=text).add_argument("id")
    args = parser.parse_args(argv)

    settings = Settings()
    settings.data_dir.mkdir(parents=True, exist_ok=True)
    if args.command == "migrate":
        migrate(settings.database_url)
        print("Database is up to date.")
        return
    engine = make_engine(settings.database_url)
    sessions = make_sessions(engine)
    try:
        if args.command == "purge":
            ctx = Context(settings, sessions, None, None, None, None)  # purge only needs the database
            for name, count in purge(ctx).items():
                print(f"{name}: {count} removed")
            return
        with sessions() as db:
            if args.command == "stats":
                for name, value in collect(db).items():
                    print(f"{name}: {value}")
            elif args.command == "delete-installation":
                db.delete(_find(db, Installation, args.id))
                db.commit()
                print("Installation deleted.")
            else:
                blocked = args.command == "block-instance"
                _find(db, Instance, args.id).blocked = blocked
                db.commit()
                print("Instance blocked." if blocked else "Instance unblocked.")
    finally:
        engine.dispose()


if __name__ == "__main__":
    main()
