"""FCM HTTP v1 data messages with service-account OAuth."""

import asyncio
import json
import time
from pathlib import Path

import httpx
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa

from .config import Settings
from .security import b64url

TOKEN_URL = "https://oauth2.googleapis.com/token"  # noqa: S105


class FCMProvider:
    def __init__(self, settings: Settings):
        account = json.loads(
            settings.fcm_service_account_json or Path(settings.fcm_service_account_file).read_text()
        )
        key = serialization.load_pem_private_key(account["private_key"].encode(), password=None)
        if not isinstance(key, rsa.RSAPrivateKey) or not account["project_id"] or not account["client_email"]:
            raise ValueError("Invalid FCM service account")
        self.key = key
        self.email = account["client_email"]
        self.url = f"https://fcm.googleapis.com/v1/projects/{account['project_id']}/messages:send"
        self.lock = asyncio.Lock()
        self.expires = 0.0

    def assertion(self) -> str:
        now = int(time.time())
        claims = {
            "iss": self.email,
            "scope": "https://www.googleapis.com/auth/firebase.messaging",
            "aud": TOKEN_URL,
            "iat": now,
            "exp": now + 3600,
        }
        header = b64url(b'{"alg":"RS256","typ":"JWT"}')
        data = f"{header}.{b64url(json.dumps(claims).encode())}"
        signature = self.key.sign(data.encode(), padding.PKCS1v15(), hashes.SHA256())
        return f"{data}.{b64url(signature)}"

    async def access_token(self, http: httpx.AsyncClient) -> str:
        async with self.lock:
            if time.monotonic() >= self.expires:
                response = await http.post(
                    TOKEN_URL,
                    data={
                        "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                        "assertion": self.assertion(),
                    },
                )
                response.raise_for_status()
                result = response.json()
                self.token = result["access_token"]
                self.expires = time.monotonic() + int(result.get("expires_in", 3600)) - 60
            return self.token

    async def send(self, http: httpx.AsyncClient, token: str, payload: dict) -> httpx.Response:
        bearer = await self.access_token(http)
        response = await http.post(
            self.url,
            headers={"Authorization": f"Bearer {bearer}"},
            json={
                "message": {
                    "token": token,
                    "data": {k: str(v) for k, v in payload.items()},
                    "android": {"priority": "high", "ttl": "86400s"},
                }
            },
        )
        if response.status_code == 401:
            self.expires = 0
        return response


def invalid_token(error: dict) -> bool:
    status = error.get("status")
    if status in ("NOT_FOUND", "UNREGISTERED"):
        return True
    for detail in error.get("details", []):
        if detail.get("errorCode") in ("UNREGISTERED", "NOT_FOUND"):
            return True
        if detail.get("errorCode") == "INVALID_ARGUMENT" or any(
            item.get("field") == "message.token" for item in detail.get("fieldViolations", [])
        ):
            return True
    return status == "INVALID_ARGUMENT" and "token" in error.get("message", "").lower()
