"""Random ids and secrets, hashing, and AES-GCM encryption of FCM tokens at rest."""

from __future__ import annotations

import hashlib
import hmac
import os
import secrets
import uuid

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

_VERSION = b"\x01"


def new_id() -> str:
    return str(uuid.uuid4())


def new_secret() -> str:
    """32 random bytes, base64url without padding."""
    return secrets.token_urlsafe(32)


def hash_secret(secret: str) -> str:
    """Plain SHA-256 is sufficient for high-entropy random secrets."""
    return hashlib.sha256(secret.encode()).hexdigest()


def secret_matches(secret: str, expected_hash: str) -> bool:
    return hmac.compare_digest(hash_secret(secret), expected_hash)


def new_salt() -> bytes:
    return os.urandom(32)


def user_hash(salt: bytes, username: str) -> str:
    return hmac.new(salt, username.casefold().encode(), hashlib.sha256).hexdigest()


class TokenCipher:
    """AES-256-GCM. The owning row id is authenticated, so a ciphertext cannot be moved to another row."""

    def __init__(self, key: bytes) -> None:
        self._aead = AESGCM(key)

    def encrypt(self, plain: str, context: str) -> bytes:
        nonce = os.urandom(12)
        return _VERSION + nonce + self._aead.encrypt(nonce, plain.encode(), context.encode())

    def decrypt(self, blob: bytes, context: str) -> str:
        """Raises cryptography.exceptions.InvalidTag on a wrong key or tampered data."""
        if blob[:1] != _VERSION:
            raise ValueError("unknown ciphertext version")
        return self._aead.decrypt(blob[1:13], blob[13:], context.encode()).decode()
