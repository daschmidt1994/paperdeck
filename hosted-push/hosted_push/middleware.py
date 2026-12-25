"""Body size limits (enforced before any parsing), security headers and a last-resort error handler."""

from __future__ import annotations

import logging

from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from .config import Settings

log = logging.getLogger(__name__)

SECURITY_HEADERS = [
    (b"x-content-type-options", b"nosniff"),
    (b"x-frame-options", b"DENY"),
    (b"referrer-policy", b"no-referrer"),
    (b"cache-control", b"no-store"),
]
CSP = (b"content-security-policy", b"default-src 'none'; frame-ancestors 'none'")


class GuardMiddleware:
    def __init__(self, app: ASGIApp, settings: Settings) -> None:
        self.app = app
        self.settings = settings

    def body_limit(self, method: str, path: str) -> int:
        if path.startswith("/v1/hooks/"):
            return self.settings.webhook_max_body
        if method == "PUT" and path.endswith("/reminders"):
            return self.settings.reminders_max_body
        return self.settings.max_body

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        path = scope["path"]
        docs = self.settings.enable_docs and path in ("/docs", "/openapi.json")
        started = False

        async def guarded_send(message: Message) -> None:
            nonlocal started
            if message["type"] == "http.response.start":
                started = True
                extra = SECURITY_HEADERS if docs else [*SECURITY_HEADERS, CSP]
                message["headers"] = [*message.get("headers", []), *extra]
            await send(message)

        async def reject(status: int, detail: str) -> None:
            await JSONResponse({"detail": detail}, status)(scope, receive, guarded_send)

        limit = self.body_limit(scope["method"], path)
        declared = dict(scope["headers"]).get(b"content-length")
        if declared is not None and (not declared.isdigit() or int(declared) > limit):
            await reject(413, "body_too_large")
            return
        body = bytearray()
        while True:
            message = await receive()
            if message["type"] != "http.request":
                return  # client disconnected
            body += message.get("body", b"")
            if len(body) > limit:
                await reject(413, "body_too_large")
                return
            if not message.get("more_body"):
                break
        replayed = False

        async def replay() -> Message:
            nonlocal replayed
            if replayed:
                return await receive()
            replayed = True
            return {"type": "http.request", "body": bytes(body), "more_body": False}

        try:
            await self.app(scope, replay, guarded_send)
        except Exception as exc:
            # Never let the server print a traceback: exception messages may quote request data.
            log.error("Unhandled %s while serving a %s request", type(exc).__name__, scope["method"])
            if not started:
                await reject(500, "internal_error")
