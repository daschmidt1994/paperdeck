"""Secrets at rest, password hashing, API tokens and log sanitising."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import re
import secrets
from pathlib import Path
from typing import Any

from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError
from cryptography.fernet import Fernet, InvalidToken
from cryptography.hazmat.primitives.kdf.scrypt import Scrypt

_hasher = PasswordHasher()


def new_id() -> str:
    import uuid

    return str(uuid.uuid4())


def hash_password(password: str) -> str:
    return _hasher.hash(password)


def verify_password(password: str, hashed: str) -> bool:
    try:
        return _hasher.verify(hashed, password)
    except (VerificationError, InvalidHashError):
        return False


def sha256_hex(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def constant_time_equals(a: str, b: str) -> bool:
    return hmac.compare_digest(a.encode(), b.encode())


def new_api_token() -> str:
    return "pdk_" + secrets.token_urlsafe(32)


def new_webhook_secret() -> str:
    return "whs_" + secrets.token_urlsafe(32)


def write_private_file(path: Path, data: str | bytes) -> None:
    """Write a file readable only by the owner (0600), atomically."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    raw = data.encode() if isinstance(data, str) else data
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as fh:
        fh.write(raw)
    os.replace(tmp, path)
    path.chmod(0o600)


class Crypto:
    """Fernet wrapper for secrets stored in the database."""

    def __init__(self, secret: str) -> None:
        digest = hashlib.sha256(b"paperdeck-fernet-v1:" + secret.encode()).digest()
        self._fernet = Fernet(base64.urlsafe_b64encode(digest))

    @classmethod
    def from_settings(cls, secret_key: str | None, data_dir: Path) -> Crypto:
        if secret_key:
            return cls(secret_key)
        key_file = data_dir / "secret.key"
        if key_file.exists():
            return cls(key_file.read_text().strip())
        generated = secrets.token_urlsafe(48)
        write_private_file(key_file, generated)
        return cls(generated)

    def encrypt(self, plain: str) -> str:
        return self._fernet.encrypt(plain.encode()).decode()

    def decrypt(self, token: str) -> str:
        try:
            return self._fernet.decrypt(token.encode()).decode()
        except InvalidToken as exc:
            raise ValueError("cannot decrypt value; PAPERDECK_SECRET_KEY changed?") from exc

    def encrypt_json(self, value: Any) -> str:
        return self.encrypt(json.dumps(value))

    def decrypt_json(self, token: str) -> Any:
        return json.loads(self.decrypt(token))


def passphrase_fernet(passphrase: str, salt: bytes) -> Fernet:
    kdf = Scrypt(salt=salt, length=32, n=2**15, r=8, p=1)
    return Fernet(base64.urlsafe_b64encode(kdf.derive(passphrase.encode())))


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def b64url_decode(value: str) -> bytes:
    return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))


_REDACTIONS = [
    (re.compile(r"(?i)\b(authorization\s*[:=]\s*)(token|bearer|basic)?\s*[^\s,;'\"]+"), r"\1[redacted]"),
    (re.compile(r"(?i)\b(token|bearer)\s+[A-Za-z0-9._~+/=-]{8,}"), r"\1 [redacted]"),
    (re.compile(r"\b(pdk|whs|tk)_[A-Za-z0-9_-]{8,}"), "[redacted]"),
    (re.compile(r"(?i)(x-paperdeck-secret\s*[:=]\s*)[^\s,;'\"]+"), r"\1[redacted]"),
    (
        re.compile(r"(?i)\b((?:password|passwd|secret|api[_-]?key|token)\s*[=:]\s*)[^\s,;'\"&]+"),
        r"\1[redacted]",
    ),
    (re.compile(r"(?i)(https?://)[^/\s:@]+:[^/\s@]+@"), r"\1[redacted]@"),
]


def sanitize(text: str, limit: int = 500) -> str:
    """Strip anything that looks like a credential from a message before logging/storing."""
    for pattern, repl in _REDACTIONS:
        text = pattern.sub(repl, text)
    return text if len(text) <= limit else text[: limit - 1] + "…"
