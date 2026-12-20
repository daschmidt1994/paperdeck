"""APNs (Apple Push Notification service) provider – token-based auth with .p8 key.

Uses JWT ES256 + httpx HTTP/2 to POST https://api.push.apple.com/3/device/<token>.
"""

from __future__ import annotations

import base64
import hashlib
import json
import time
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Any

from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.serialization import load_pem_private_key

if TYPE_CHECKING:
    import httpx


@dataclass(slots=True)
class Outcome:
    kind: str  # ok | retry | permanent | gone
    error: str | None = None
    retry_after: float | None = None


@dataclass(slots=True)
class _JwtCache:
    """JWT access token cached until ~50 min."""

    token: str
    expires_at: float  # monotonic seconds


def _load_private_key(key_content: str) -> Any:
    """Load an ES256 .p8 or PEM private key."""
    return load_pem_private_key(key_content.encode(), password=None)


def _create_jwt(key_id: str, team_id: str, private_key: Any, issued_at: int | None = None) -> str:
    """Create a JWT bearer token (ES256) for APNs."""
    if issued_at is None:
        issued_at = int(time.time())
    header = {"alg": "ES256", "typ": "JWT", "kid": key_id}
    payload = {
        "iss": team_id,
        "iat": issued_at,
    }
    header_b64 = base64.urlsafe_b64encode(json.dumps(header, separators=(",", ":")).encode()).rstrip(b"=").decode()
    payload_b64 = base64.urlsafe_b64encode(json.dumps(payload, separators=(",", ":")).encode()).rstrip(b"=").decode()
    signing_input = f"{header_b64}.{payload_b64}"
    signature = private_key.sign(signing_input.encode(), ec.ECDSA(hashlib.sha256()))
    sig_b64 = base64.urlsafe_b64encode(signature).rstrip(b"=").decode()
    return f"{header_b64}.{payload_b64}.{sig_b64}"


class ApnsProvider:
    """APNs notification sender with JWT Bearer auth and HTTP/2."""

    SANDBOX_HOST = "api.sandbox.push.apple.com"
    PRODUCTION_HOST = "api.push.apple.com"
    PUSH_TYPE = "alert"
    CACHE_TTL_SECONDS = 3000  # 50 minutes (Apple recommends ≤ 60 min)

    def __init__(self, key_id: str, team_id: str, topic: str, environment: str = "production") -> None:
        self.key_id = key_id
        self.team_id = team_id
        self.topic = topic
        self.environment = environment
        self._host = (
            self.SANDBOX_HOST if environment == "sandbox" else self.PRODUCTION_HOST
        )
        self._private_key: Any | None = None
        self._jwt_cache: _JwtCache | None = None

    @classmethod
    def from_settings(cls, settings: Any) -> ApnsProvider:
        """Build provider instance from Settings object."""
        environment = getattr(settings, "apns_environment", "production")
        topic = getattr(settings, "apns_topic", "at.daschmidt.paperdeck")
        key_id = settings.apns_key_id or ""
        team_id = settings.apns_team_id or ""

        key_content = ""
        if settings.apns_key:
            key_content = settings.apns_key
        elif settings.apns_key_file:
            path = Path(str(settings.apns_key_file))
            if path.exists():
                key_content = path.read_text()

        return cls(key_id=key_id, team_id=team_id, topic=topic, environment=environment)

    def _sign(self) -> str:
        """Create (or cache) the JWT bearer token."""
        if self._jwt_cache and time.monotonic() < self._jwt_cache.expires_at:
            return self._jwt_cache.token

        if self._private_key is None:
            raise ValueError("APNs key not loaded")

        now = int(time.time())
        jwt_token = _create_jwt(self.key_id, self.team_id, self._private_key, now)
        self._jwt_cache = _JwtCache(token=jwt_token, expires_at=time.monotonic() + self.CACHE_TTL_SECONDS)
        return jwt_token

    def set_key(self, key_content: str) -> None:
        """Set or reload the .p8 key content."""
        self._private_key = _load_private_key(key_content)
        self._jwt_cache = None

    def set_key_from_file(self, path: str | Path) -> None:
        """Load key from file."""
        self.set_key(Path(path).read_text())

    def build_payload(
        self, event_type: str, privacy: str, doc_id: int | None = None, title: str | None = None,
        instance: str | None = None, rule: str | None = None,
    ) -> dict[str, Any]:
        """Build APNs aps + custom payload."""
        from .texts import HIDDEN, event_text

        lang = "en"
        text = event_text(event_type, lang, title) if privacy != "hidden" else HIDDEN["en"]

        aps = {"alert": text, "mutable-content": 1, "sound": "default"}
        custom = {
            "v": 1,
            "id": "",  # filled later
            "type": event_type,
            "prio": "high",
            "ts": "",
        }
        if instance:
            custom["instance"] = instance
        if doc_id is not None:
            custom["doc"] = doc_id
        if rule:
            custom["rule"] = rule

        body: dict[str, Any] = {"aps": aps}
        body.update(custom)
        return body

    def get_endpoint_url(self, device_token: str) -> str:
        return f"https://{self._host}/3/device/{device_token}"

    async def send(self, http: httpx.AsyncClient, device_token: str, payload_json: str, *,
                   thread_id: str | None = None, apns_collapse_id: str | None = None) -> Outcome:
        """Send a notification. Returns an Outcome."""
        headers = {
            "apns-topic": self.topic,
            "apns-push-type": self.PUSH_TYPE,
            "authorization": f"bearer {self._sign()}",
            "apns-priority": "10",
            "content-type": "application/json",
        }
        if apns_collapse_id:
            headers["apns-collapse-id"] = apns_collapse_id

        url = self.get_endpoint_url(device_token)
        try:
            resp = await http.post(url, content=payload_json.encode(), headers=headers)
        except Exception as exc:
            return Outcome("retry", f"connection failed: {type(exc).__name__}")

        code = resp.status_code
        if 200 <= code < 300:
            return Outcome("ok")
        if code in (404, 410):
            return Outcome("gone", f"device gone (HTTP {code})")
        body = resp.text[:200]
        if code == 429 or code >= 500:
            return Outcome("retry", f"push service returned HTTP {code} ({body})")
        return Outcome("permanent", f"rejected (HTTP {code}): {body}")
