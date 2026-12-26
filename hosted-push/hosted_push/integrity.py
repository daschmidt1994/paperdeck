"""Play Integrity verification with a *classic* request.

The classic request is the variant that carries a server-issued nonce (``requestDetails.nonce``); standard
requests only carry an app-chosen ``requestHash``. Google decrypts and verifies the token
(``decodeIntegrityToken``), this module checks the decoded verdicts. Replay protection is ours: each nonce is
single use and expires after five minutes.
"""

from __future__ import annotations

import logging

import httpx

from .google import GoogleAuthError, ServiceAccount

log = logging.getLogger(__name__)

SCOPE = "https://www.googleapis.com/auth/playintegrity"


class IntegrityRejected(Exception):
    """The token does not prove a genuine app on a genuine device."""


class IntegrityUnavailable(Exception):
    """Google could not be asked; the client may retry with a new nonce."""


def check_verdict(payload: dict, package: str, nonce: str) -> None:
    try:
        request = payload["requestDetails"]
        app = payload["appIntegrity"]
        devices = payload.get("deviceIntegrity", {}).get("deviceRecognitionVerdict", [])
        checks = {
            "package": request["requestPackageName"] == package
            and app.get("packageName", package) == package,
            "nonce": str(request.get("nonce", "")).rstrip("=") == nonce,
            "app": app["appRecognitionVerdict"] == "PLAY_RECOGNIZED",
            "device": isinstance(devices, list) and "MEETS_DEVICE_INTEGRITY" in devices,
        }
    except (KeyError, TypeError, AttributeError):
        raise IntegrityRejected("malformed payload") from None
    failed = [name for name, passed in checks.items() if not passed]
    if failed:
        raise IntegrityRejected(", ".join(failed))


class PlayIntegrity:
    def __init__(self, account: ServiceAccount, package: str, http: httpx.AsyncClient) -> None:
        self.account = account
        self.package = package
        self.http = http

    async def verify(self, token: str, nonce: str) -> None:
        url = f"https://playintegrity.googleapis.com/v1/{self.package}:decodeIntegrityToken"
        try:
            bearer = await self.account.access_token(self.http)
            response = await self.http.post(
                url, json={"integrityToken": token}, headers={"Authorization": f"Bearer {bearer}"}
            )
        except (httpx.HTTPError, GoogleAuthError) as exc:
            log.error("Play Integrity request failed: %s", type(exc).__name__)
            raise IntegrityUnavailable from None
        if response.status_code == 400:
            raise IntegrityRejected("token not decodable")
        if response.status_code != 200:
            if response.status_code == 401:
                self.account.invalidate()
            log.error("Play Integrity answered HTTP %d", response.status_code)
            raise IntegrityUnavailable
        try:
            payload = response.json()["tokenPayloadExternal"]
        except (ValueError, KeyError, TypeError):
            raise IntegrityUnavailable from None
        check_verdict(payload, self.package, nonce)
