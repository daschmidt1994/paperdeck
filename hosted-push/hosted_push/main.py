"""Application factory. Run with exactly one uvicorn worker: rate limits and loops live in process memory."""

from __future__ import annotations

import asyncio
import logging
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

from . import fcm, hooks, integrity
from .api import installations, instances, ops, reminders
from .config import Settings
from .context import Context, Limiters
from .crypto import TokenCipher
from .db import make_engine, make_sessions
from .google import ServiceAccount
from .logging_setup import configure_logging
from .middleware import GuardMiddleware
from .scheduler import start_loops
from .schemas import Error

log = logging.getLogger(__name__)

VERSION = "0.1.0"


def create_app(
    settings: Settings | None = None,
    *,
    http: httpx.AsyncClient | None = None,
    background: bool = True,
) -> FastAPI:
    """Build the app; raises on invalid configuration so that a broken deployment does not start."""
    settings = settings or Settings()
    configure_logging(settings.log_level)
    client = http or httpx.AsyncClient(timeout=10)
    engine = make_engine(settings.database_url)
    fcm_account = ServiceAccount(settings.fcm_service_account_file, fcm.SCOPE)
    verifier = None
    if settings.integrity_mode == "play":
        verifier = integrity.PlayIntegrity(
            ServiceAccount(settings.integrity_service_account_file, integrity.SCOPE),
            settings.integrity_package,
            client,
        )
    else:
        log.warning("HP_INTEGRITY_MODE=off: registrations are NOT verified. Never use this in production.")
    ctx = Context(
        settings=settings,
        sessions=make_sessions(engine),
        cipher=TokenCipher(settings.enc_key_bytes),
        fcm=fcm.FCMClient(fcm_account, client, settings.fcm_concurrency),
        integrity=verifier,
        limiters=Limiters(settings),
    )

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        loops = start_loops(ctx) if background else []
        try:
            yield
        finally:
            for task in loops:
                task.cancel()
            await asyncio.gather(*loops, return_exceptions=True)
            await ctx.drain()
            if http is None:
                await client.aclose()
            engine.dispose()

    app = FastAPI(
        title="Paperdeck Hosted Push",
        version=VERSION,
        lifespan=lifespan,
        docs_url="/docs" if settings.enable_docs else None,
        openapi_url="/openapi.json" if settings.enable_docs else None,
        redoc_url=None,
        redirect_slashes=False,
        responses={code: {"model": Error} for code in (400, 401, 403, 404, 409, 413, 422, 429)},
    )
    app.state.ctx = ctx
    app.add_middleware(GuardMiddleware, settings=settings)

    @app.exception_handler(RequestValidationError)
    async def invalid(_: Request, exc: RequestValidationError) -> JSONResponse:
        # The default handler would echo the submitted values.
        if any(error.get("type") == "json_invalid" for error in exc.errors()):
            return JSONResponse({"detail": "bad_request"}, 400)
        return JSONResponse({"detail": "validation_error"}, 422)

    @app.exception_handler(StarletteHTTPException)
    async def http_error(_: Request, exc: StarletteHTTPException) -> JSONResponse:
        detail = {"Not Found": "not_found", "Method Not Allowed": "method_not_allowed"}.get(
            exc.detail, exc.detail
        )
        return JSONResponse({"detail": detail}, exc.status_code, headers=exc.headers)

    for module in (installations, instances, reminders, hooks, ops):
        app.include_router(module.router)
    return app
