"""Server VAPID key (generated once, stored encrypted)."""

from __future__ import annotations

from cryptography.hazmat.primitives import serialization
from py_vapid import Vapid

from .context import AppContext
from .security import b64url
from .settings_store import get_setting, set_setting

_KEY = "vapid_private_pem_enc"


def load_vapid(ctx: AppContext) -> Vapid:
    with ctx.scope() as db:
        enc = get_setting(db, _KEY)
        if enc:
            return Vapid.from_pem(ctx.crypto.decrypt(enc).encode())
        vapid = Vapid()
        vapid.generate_keys()
        set_setting(db, _KEY, ctx.crypto.encrypt(vapid.private_pem().decode()))
        return vapid


def public_key_b64(vapid: Vapid) -> str:
    raw = vapid.public_key.public_bytes(
        encoding=serialization.Encoding.X962, format=serialization.PublicFormat.UncompressedPoint
    )
    return b64url(raw)
