"""One token-authenticated APNs provider per server, shared by both environments."""

import json
import time
from pathlib import Path

import httpx
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils

from .config import Settings
from .security import b64url


class ApnsProvider:
    def __init__(self, settings: Settings):
        pem = settings.apns_key or Path(settings.apns_key_file).read_text()
        key = serialization.load_pem_private_key(pem.encode(), password=None)
        if not isinstance(key, ec.EllipticCurvePrivateKey) or not isinstance(key.curve, ec.SECP256R1):
            raise ValueError("Expected a P-256 APNs key")
        self.key = key
        self.topic = settings.apns_topic
        self.kid = settings.apns_key_id
        self.team = settings.apns_team_id
        self.expires = 0.0

    def token(self) -> str:
        if time.monotonic() >= self.expires:
            header = b64url(json.dumps({"alg": "ES256", "kid": self.kid}).encode())
            claims = b64url(json.dumps({"iss": self.team, "iat": int(time.time())}).encode())
            data = f"{header}.{claims}"
            # JOSE uses fixed-width R || S, while cryptography returns ASN.1 DER.
            der = self.key.sign(data.encode(), ec.ECDSA(hashes.SHA256()))
            r, s = utils.decode_dss_signature(der)
            self.jwt = f"{data}.{b64url(r.to_bytes(32) + s.to_bytes(32))}"
            self.expires = time.monotonic() + 3000
        return self.jwt

    async def send(
        self, http: httpx.AsyncClient, token: str, environment: str, payload: dict, alert: str
    ) -> httpx.Response:
        host = "api.sandbox.push.apple.com" if environment == "sandbox" else "api.push.apple.com"
        return await http.post(
            f"https://{host}/3/device/{token}",
            headers={
                "authorization": f"bearer {self.token()}",
                "apns-topic": self.topic,
                "apns-push-type": "alert",
                "apns-priority": "10",
                "apns-expiration": str(int(time.time()) + 86400),
                "apns-collapse-id": payload["id"],
            },
            json={
                "aps": {"alert": alert, "sound": "default"},
                **{k: v for k, v in payload.items() if k != "title"},
            },
        )
