"""OAuth access tokens for a Google service account (JWT bearer grant, signed with google-auth)."""

from __future__ import annotations

import asyncio
import json
import time
from pathlib import Path

import httpx
from google.auth import crypt, jwt

TOKEN_URL = "https://oauth2.googleapis.com/token"  # noqa: S105


class GoogleAuthError(Exception):
    """Fetching an access token failed (never carries the response body)."""


class ServiceAccount:
    def __init__(self, path: Path, scope: str) -> None:
        try:
            info = json.loads(Path(path).read_text())
            self.email: str = info["client_email"]
            self.project_id: str = info["project_id"]
            self._signer = crypt.RSASigner.from_service_account_info(info)
        except (OSError, ValueError, KeyError, TypeError) as exc:
            # Do not chain: parser messages may quote key material.
            raise ValueError(f"Invalid Google service account file ({type(exc).__name__})") from None
        self.scope = scope
        self._lock = asyncio.Lock()
        self._token = ""
        self._expires = 0.0

    def invalidate(self) -> None:
        self._expires = 0.0

    async def access_token(self, http: httpx.AsyncClient) -> str:
        async with self._lock:
            if time.monotonic() >= self._expires:
                now = int(time.time())
                claims = {
                    "iss": self.email,
                    "scope": self.scope,
                    "aud": TOKEN_URL,
                    "iat": now,
                    "exp": now + 3600,
                }
                try:
                    response = await http.post(
                        TOKEN_URL,
                        data={
                            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                            "assertion": jwt.encode(self._signer, claims).decode(),
                        },
                    )
                    response.raise_for_status()
                    result = response.json()
                    self._token = result["access_token"]
                    self._expires = time.monotonic() + int(result.get("expires_in", 3600)) - 60
                except (httpx.HTTPError, ValueError, KeyError) as exc:
                    raise GoogleAuthError(type(exc).__name__) from None
            return self._token
