"""FCM (Firebase Cloud Messaging) v1 HTTP API provider.

Uses a service account JSON for OAuth2 JWT bearer auth (RS256), then POSTs to
https://fcm.googleapis.com/v1/projects/<project_id>/messages:send with DATA-only messages.
"""

from __future__ import annotations

import base64
import hashlib
import json
import time
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Any

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa


# Re-exported from delivery; keep in sync for standalone use.
@dataclass(slots=True)
class Outcome:
    kind: str  # ok | retry | permanent | gone
    error: str | None = None
    retry_after: float | None = None


if TYPE_CHECKING:
    import httpx


@dataclass(slots=True)
class _OAuthCache:
    """Access token cached until ~30 min before expiry."""

    token: str
    expires_at_mono: float  # monotonic seconds


def _create_jwt_assertion(client_email: str, private_key_raw: bytes, scope: str, audience: str) -> str:
    """Create an OAuth2 JWT bearer assertion (RS256)."""
    now = int(time.time())
    header = {"alg": "RS256", "typ": "JWT"}
    payload = {
        "iss": client_email,
        "scope": scope,
        "aud": audience,
        "exp": now + 3600,
        "iat": now,
    }
    h_b64 = base64.urlsafe_b64encode(
        json.dumps(header, separators=(",", ":")).encode()
    ).rstrip(b"=").decode()
    p_b64 = base64.urlsafe_b64encode(
        json.dumps(payload, separators=(",", ":")).encode()
    ).rstrip(b"=").decode()
    signing_input = f"{h_b64}.{p_b64}"
    key = serialization.load_pem_private_key(private_key_raw, password=None)
    signature = key.sign(signing_input.encode(), rsa.PKCS1v15(), hashlib.sha256())
    sig_b64 = base64.urlsafe_b64encode(signature).rstrip(b"=").decode()
    return f"{h_b64}.{p_b64}.{sig_b64}"


class FCMProvider:
    """FCM v1 notification sender with service-account-based OAuth2."""

    AUTH_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
    TOKEN_URL = "https://oauth2.googleapis.com/token"
    CACHE_TTL_SECONDS = 30 * 60  # 30 minutes

    def __init__(self, project_id: str, service_account_json: str) -> None:
        self.project_id = project_id
        self._credentials: dict[str, Any] | None = None
        self._oauth_cache: _OAuthCache | None = None
        self._private_key_raw: bytes = b""
        self._client_email: str | None = None

        parsed = json.loads(service_account_json)
        self._credentials = parsed
        pk = parsed.get("private_key")
        if pk:
            self._private_key_raw = pk.encode() if isinstance(pk, str) else str(pk).encode()
        self._client_email = parsed.get("client_email")
        pid = parsed.get("project_id")
        if pid:
            self.project_id = pid

    @classmethod
    def from_settings(cls, settings: Any) -> FCMProvider:
        """Build provider instance from Settings object."""
        sa_json = ""
        if settings.fcm_service_account_json:
            sa_json = settings.fcm_service_account_json
        elif settings.fcm_service_account_file:
            path = Path(str(settings.fcm_service_account_file))
            if path.exists():
                sa_json = path.read_text()
        return cls(project_id=getattr(settings, "fcm_project_id", ""), service_account_json=sa_json)

    def set_service_account(self, json_str: str) -> None:
        """Set or reload service account JSON."""
        self._credentials = json.loads(json_str)
        pk = self._credentials.get("private_key")
        if pk:
            self._private_key_raw = pk.encode() if isinstance(pk, str) else str(pk).encode()
        self._client_email = self._credentials.get("client_email")
        p = self._credentials.get("project_id")
        if p:
            self.project_id = p
        self._oauth_cache = None

    async def _get_access_token(self, http: httpx.AsyncClient) -> str:
        """Obtain a short-lived OAuth2 access token via JWT assertion."""
        if self._oauth_cache and time.monotonic() < self._oauth_cache.expires_at:
            return self._oauth_cache.token

        assertion = _create_jwt_assertion(
            self._client_email, self._private_key_raw,
            self.AUTH_SCOPE, self.TOKEN_URL,
        )

        resp = await http.post(
            self.TOKEN_URL,
            data={"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": assertion},
            timeout=10.0,
        )
        resp.raise_for_status()
        token_data = resp.json()
        self._oauth_cache = _OAuthCache(
            token=token_data["access_token"],
            expires_at_mono=time.monotonic() + token_data.get("expires_in", 3600) - 60,
        )
        return self._oauth_cache.token

    def build_payload(self, event_type: str, privacy: str, doc_id: int | None = None,
                      title: str | None = None, instance: str | None = None) -> dict[str, Any]:
        """Build FCM DATA message payload."""
        from .texts import HIDDEN, event_text

        lang = "en"
        if privacy == "hidden":
            text = HIDDEN["de"]
        else:
            text = event_text(event_type, lang, title if privacy == "full" else None)

        custom: dict[str, str] = {}
        if instance:
            custom["instance"] = instance
        if doc_id is not None:
            custom["doc"] = str(doc_id)
        custom["type"] = event_type
        custom["prio"] = "high"

        data: dict[str, str] = {"text": text}
        if custom:
            data["meta"] = json.dumps(custom)

        return {
            "message": {
                "token": "",  # filled by caller
                "android": {
                    "notification": {"title": "Paperdeck", "body": text},
                    "data": data,
                },
                "data": data,
            }
        }

    def get_send_url(self) -> str:
        return f"https://fcm.googleapis.com/v1/projects/{self.project_id}/messages:send"

    async def send(self, http: httpx.AsyncClient, device_token: str,
                   payload: dict[str, Any]) -> Outcome:
        """Send a notification. Returns an Outcome."""
        url = self.get_send_url()
        payload["message"]["token"] = device_token

        headers = {
            "Authorization": f"Bearer {await self._get_access_token(http)}",
            "Content-Type": "application/json",
        }

        try:
            resp = await http.post(url, json=payload, headers=headers)
        except Exception as exc:
            return Outcome("retry", f"connection failed: {type(exc).__name__}")

        code = resp.status_code
        if 200 <= code < 300:
            return Outcome("ok")
        body = resp.text[:200]
        if code == 400 or "INVALID_ARGUMENT" in body:
            return Outcome("gone", f"bad device token (HTTP {code}): {body}")
        if code == 429 or code >= 500:
            return Outcome("retry", f"push service returned HTTP {code} ({body})")
        return Outcome("permanent", f"rejected (HTTP {code}): {body}")
