"""FastAPI application factory (``uvicorn app.main:create_app --factory``)."""

from __future__ import annotations

import asyncio
import logging
import re
import time
import uuid
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, Request, Response
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy import text

from . import __version__, api, hooks, ui
from .config import Settings, get_settings
from .context import AppContext
from .db import make_engine, make_session_factory
from .delivery import delivery_tick
from .logging_setup import configure_logging, request_id_var
from .loops import Loops, check_updates, maintenance
from .migrate import upgrade
from .reminders import scheduler_tick
from .security import Crypto
from .services import ensure_admin
from .sync import poll_tick

log = logging.getLogger("paperdeck")
_REQUEST_ID = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
STATIC_DIR = Path(__file__).parent / "static"
CSP = (
    "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; "
    "base-uri 'none'; form-action 'self'; frame-ancestors 'none'"
)


def build_context(settings: Settings) -> AppContext:
    if settings.is_sqlite:
        settings.data_dir.mkdir(parents=True, exist_ok=True)
    engine = make_engine(settings.effective_database_url)
    crypto = Crypto.from_settings(settings.secret_key, settings.data_dir)
    return AppContext(
        settings=settings, crypto=crypto, engine=engine, session_factory=make_session_factory(engine)
    )


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        configure_logging(settings.log_level, settings.log_json)
        ctx = build_context(settings)
        if settings.auto_migrate:
            await asyncio.to_thread(upgrade, settings.effective_database_url)
        await asyncio.to_thread(ensure_admin, ctx)
        app.state.ctx = ctx
        loops = Loops(ctx)
        app.state.loops = loops
        if settings.start_background_loops:
            schedule: dict[str, float] = {}
            loops.start("poller", 5, lambda: poll_tick(ctx, schedule), stale_after=1800)
            loops.start(
                "scheduler", settings.scheduler_seconds, lambda: scheduler_tick(ctx), stale_after=1800
            )
            loops.start("delivery", 2, lambda: delivery_tick(ctx), stale_after=600)
            loops.start("maintenance", 3600, lambda: asyncio.to_thread(maintenance, ctx), stale_after=7200)
            if settings.update_check:
                loops.start("updatecheck", 6 * 3600, lambda: check_updates(ctx), stale_after=8 * 3600)
        log.info("paperdeck push server %s started", __version__)
        try:
            yield
        finally:
            await loops.stop()
            for task in list(ctx.background):
                task.cancel()
            ctx.engine.dispose()

    app = FastAPI(
        title="Paperdeck Push Server",
        version=__version__,
        description="REST API used by the Paperdeck Android app. Authenticate with `Authorization: Bearer <api token>`.",
        lifespan=lifespan,
        docs_url=None,  # the bundled Swagger UI would load assets from a CDN
        redoc_url=None,
        openapi_url="/api/v1/openapi.json",
    )

    @app.middleware("http")
    async def request_context(request: Request, call_next) -> Response:
        incoming = request.headers.get("x-request-id", "")
        rid = incoming if _REQUEST_ID.match(incoming) else uuid.uuid4().hex[:16]
        token = request_id_var.set(rid)
        started = time.monotonic()
        try:
            response = await call_next(request)
        except Exception:
            log.exception("unhandled error: %s %s", request.method, request.url.path)
            response = JSONResponse({"detail": "internal server error"}, status_code=500)
        finally:
            request_id_var.reset(token)
        response.headers["X-Request-ID"] = rid
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "same-origin"
        if not request.url.path.startswith("/api/"):
            response.headers["Content-Security-Policy"] = CSP
            response.headers["X-Frame-Options"] = "DENY"
            response.headers["Cache-Control"] = "no-store"
        if request.url.path not in ("/healthz",):
            log.info(
                "%s %s -> %d",
                request.method,
                request.url.path,
                response.status_code,
                extra={"duration_ms": int((time.monotonic() - started) * 1000)},
            )
        return response

    @app.get("/healthz", include_in_schema=False)
    def healthz() -> dict[str, str]:
        return {"status": "ok", "version": __version__}

    @app.get("/readyz", include_in_schema=False)
    def readyz(request: Request):
        ctx: AppContext = request.app.state.ctx
        problems: list[str] = []
        try:
            with ctx.engine.connect() as conn:
                conn.execute(text("SELECT 1"))
        except Exception:  # noqa: BLE001
            problems.append("database")
        loops_health = request.app.state.loops.health()
        problems += [f"loop:{name}" for name, alive in loops_health.items() if not alive]
        body = {
            "status": "ready" if not problems else "unavailable",
            "problems": problems,
            "loops": loops_health,
        }
        return JSONResponse(body, status_code=200 if not problems else 503)

    app.add_exception_handler(ui.LoginRequired, ui.login_required_handler)
    app.include_router(api.router)
    app.include_router(hooks.router)
    app.include_router(ui.router)
    app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")
    return app
