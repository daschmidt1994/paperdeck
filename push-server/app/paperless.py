"""Small async client for the Paperless-ngx REST API (contract: docs/research/paperless-ngx-3.6.2-openapi.json)."""

from __future__ import annotations

import contextlib
import ssl
from collections.abc import AsyncIterator
from dataclasses import dataclass, field
from typing import Any

import httpx

from .models import Instance
from .security import Crypto, sanitize

API_VERSION = 10  # Accept: application/json; version=10 (supported by Paperless-ngx 2.x/3.x as 9 and 10)
USER_AGENT = "Paperdeck-Push-Server"


class PaperlessError(Exception):
    def __init__(self, message: str, *, kind: str = "http", status: int | None = None) -> None:
        super().__init__(message)
        self.kind = kind  # network | auth | http
        self.status = status


@dataclass
class Connection:
    base_url: str
    token: str
    headers: dict[str, str] = field(default_factory=dict)
    ca_pem: str | None = None
    verify_tls: bool = True

    @classmethod
    def from_instance(cls, instance: Instance, crypto: Crypto) -> Connection:
        headers = crypto.decrypt_json(instance.headers_enc) if instance.headers_enc else {}
        return cls(
            base_url=instance.base_url.rstrip("/"),
            token=crypto.decrypt(instance.token_enc),
            headers=headers,
            ca_pem=instance.ca_pem,
            verify_tls=instance.verify_tls,
        )


class PaperlessClient:
    def __init__(
        self, conn: Connection, *, timeout: float = 20.0, etags: dict[str, str] | None = None
    ) -> None:
        verify: ssl.SSLContext | bool = (
            ssl.create_default_context(cadata=conn.ca_pem) if conn.ca_pem else conn.verify_tls
        )
        headers = {
            **conn.headers,
            "Authorization": f"Token {conn.token}",
            "Accept": f"application/json; version={API_VERSION}",
            "User-Agent": USER_AGENT,
        }
        self._client = httpx.AsyncClient(
            base_url=conn.base_url, headers=headers, verify=verify, timeout=timeout, follow_redirects=False
        )
        self._etags = etags if etags is not None else {}
        self._key = conn.base_url
        self.version: str | None = None
        self.api_version: int | None = None

    async def __aenter__(self) -> PaperlessClient:
        return self

    async def __aexit__(self, *exc: object) -> None:
        await self._client.aclose()

    async def get(
        self, path: str, params: dict[str, Any] | None = None, *, use_etag: bool = False
    ) -> httpx.Response | None:
        """GET ``path``; returns ``None`` on 304 when ``use_etag`` is set and the content did not change."""
        headers: dict[str, str] = {}
        cache_key = f"{self._key}|{path}|{sorted((params or {}).items())}"
        if use_etag and cache_key in self._etags:
            headers["If-None-Match"] = self._etags[cache_key]
        try:
            resp = await self._client.get(path, params=params, headers=headers)
        except httpx.TransportError as exc:
            raise PaperlessError(
                f"cannot reach Paperless-ngx ({type(exc).__name__})", kind="network"
            ) from exc
        self.version = resp.headers.get("x-version") or self.version
        with contextlib.suppress(KeyError, ValueError):
            self.api_version = int(resp.headers["x-api-version"])
        if resp.status_code == 304 and use_etag:
            return None
        if resp.status_code in (401, 403):
            raise PaperlessError(
                f"Paperless-ngx rejected the API token (HTTP {resp.status_code})",
                kind="auth",
                status=resp.status_code,
            )
        if resp.status_code >= 400:
            raise PaperlessError(
                f"Paperless-ngx returned HTTP {resp.status_code} for {path}", status=resp.status_code
            )
        if use_etag and (etag := resp.headers.get("etag")):
            self._etags[cache_key] = etag
        return resp

    async def send(self, method: str, path: str, body: dict[str, Any]) -> Any:
        """POST/PATCH JSON (used only for the optional workflow setup)."""
        try:
            resp = await self._client.request(method, path, json=body)
        except httpx.TransportError as exc:
            raise PaperlessError(
                f"cannot reach Paperless-ngx ({type(exc).__name__})", kind="network"
            ) from exc
        if resp.status_code in (401, 403):
            raise PaperlessError(
                f"Paperless-ngx denied {method} {path} (HTTP {resp.status_code}); the token's user needs workflow permissions",
                kind="auth",
                status=resp.status_code,
            )
        if resp.status_code >= 400:
            raise PaperlessError(
                f"Paperless-ngx returned HTTP {resp.status_code} for {method} {path}: {sanitize(resp.text, 200)}",
                status=resp.status_code,
            )
        return resp.json()

    async def json(self, path: str, params: dict[str, Any] | None = None, *, use_etag: bool = False) -> Any:
        resp = await self.get(path, params, use_etag=use_etag)
        if resp is None:
            return None
        try:
            return resp.json()
        except ValueError as exc:
            raise PaperlessError(f"Paperless-ngx returned invalid JSON for {path}", kind="http") from exc

    async def pages(
        self, path: str, params: dict[str, Any] | None = None, *, page_size: int = 100, max_pages: int = 50
    ) -> AsyncIterator[list[dict[str, Any]]]:
        """Iterate over the ``results`` lists of a paginated endpoint."""
        for page in range(1, max_pages + 1):
            data = await self.json(path, {**(params or {}), "page": page, "page_size": page_size})
            results = data.get("results", []) if isinstance(data, dict) else data
            yield results
            if not isinstance(data, dict) or not data.get("next"):
                return

    async def probe(self) -> dict[str, Any]:
        """Verify URL, token and document access. Returns version information."""
        data = await self.json("/api/documents/", {"page_size": 1, "fields": "id"})
        if not isinstance(data, dict) or "count" not in data:
            raise PaperlessError("the URL does not look like a Paperless-ngx API")
        return {"version": self.version, "api_version": self.api_version, "document_count": data["count"]}


def describe_error(exc: BaseException) -> str:
    return sanitize(str(exc) or type(exc).__name__, limit=300)
