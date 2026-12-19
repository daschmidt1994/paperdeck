"""Key/value settings stored in the database (push defaults, VAPID key, update-check state)."""

from __future__ import annotations

from dataclasses import dataclass

from sqlalchemy.orm import Session

from .context import AppContext
from .models import Setting


def get_setting(db: Session, key: str) -> str | None:
    row = db.get(Setting, key)
    return row.value if row else None


def set_setting(db: Session, key: str, value: str | None) -> None:
    row = db.get(Setting, key)
    if value is None:
        if row:
            db.delete(row)
        return
    if row:
        row.value = value
    else:
        db.add(Setting(key=key, value=value))


@dataclass
class PushDefaults:
    ntfy_url: str | None
    ntfy_token: str | None


def push_defaults(ctx: AppContext, db: Session) -> PushDefaults:
    """Default ntfy server/token: UI setting first, then the PAPERDECK_NTFY_* environment."""
    url = get_setting(db, "default_ntfy_url") or ctx.settings.ntfy_url
    token_enc = get_setting(db, "default_ntfy_token_enc")
    token = ctx.crypto.decrypt(token_enc) if token_enc else ctx.settings.ntfy_token
    return PushDefaults(url.rstrip("/") if url else None, token)
