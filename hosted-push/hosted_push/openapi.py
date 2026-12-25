"""Print the OpenAPI description: python -m hosted_push.openapi > ../docs/dev/hosted-push-openapi.json"""

from __future__ import annotations

import base64
import json
import tempfile
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

from .config import Settings
from .main import create_app


def schema() -> dict:
    """Build the app with a throwaway service account; nothing is contacted and no database is opened."""
    with tempfile.TemporaryDirectory() as directory:
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        pem = key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
        )
        account = Path(directory) / "account.json"
        account.write_text(
            json.dumps(
                {"private_key": pem.decode(), "client_email": "x@example.com", "project_id": "example"}
            )
        )
        settings = Settings(
            data_dir=Path(directory),
            public_url="https://push.example.com",
            enc_key=base64.b64encode(bytes(32)).decode(),
            fcm_service_account_file=account,
            integrity_mode="play",
            log_level="ERROR",
        )
        return create_app(settings, background=False).openapi()


if __name__ == "__main__":
    print(json.dumps(schema(), indent=2, sort_keys=True))
