"""FastAPI application factory and lifespan wiring."""
from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import text

from app import models  # noqa: F401 - ensure every model is registered
from app.api.router import api_router
from app.core.config import get_settings
from app.core.exceptions import register_exception_handlers
from app.core.logging import configure_logging, get_logger
from app.core.middleware import RequestContextMiddleware
from app.core.timeutils import utcnow
from app.db.base import Base
from app.db.session import dispose_engine, get_engine, get_sessionmaker
from app.services import notification_service, settings_service, user_service
from app.workers.price_tracker_worker import start_worker, stop_worker

logger = get_logger(__name__)


def _startup_tasks() -> None:
    settings = get_settings()
    if not settings.is_production:
        # Convenience for local development; production uses Alembic migrations.
        Base.metadata.create_all(get_engine())

    session = get_sessionmaker()()
    try:
        settings_service.ensure_defaults(session)
        admin = user_service.ensure_bootstrap_admin(session)
        if admin is not None:
            logger.info("bootstrap_admin_ready", extra={"email": admin.email})
    finally:
        session.close()


async def _retry_startup_tasks(delay: float, ready: asyncio.Event) -> None:
    """Retry development startup work until the database is reachable."""
    while True:
        await asyncio.sleep(delay)
        try:
            await asyncio.to_thread(_startup_tasks)
        except asyncio.CancelledError:
            raise
        except Exception as exc:  # noqa: BLE001 - keep the server up
            logger.warning("startup_db_retry_failed", extra={"error": str(exc)})
            continue
        logger.info("startup_db_recovered")
        ready.set()
        return


async def _start_tracker_when_ready(ready: asyncio.Event, environment: str) -> None:
    """Hold the price tracker until the database has been reached once."""
    await ready.wait()
    if environment.lower() == "test":
        return
    task = start_worker()
    try:
        await task
    finally:
        await stop_worker(task)


@asynccontextmanager
async def lifespan(app: FastAPI):
    configure_logging()
    settings = get_settings()
    db_ready = asyncio.Event()
    retry_task: asyncio.Task | None = None
    try:
        _startup_tasks()
        db_ready.set()
    except Exception as exc:  # noqa: BLE001 - production must still fail fast
        if settings.is_production:
            raise
        logger.warning(
            "startup_db_unavailable",
            extra={
                "error": str(exc),
                "retry_seconds": settings.startup_db_retry_seconds,
            },
        )
        retry_task = asyncio.create_task(
            _retry_startup_tasks(settings.startup_db_retry_seconds, db_ready),
            name="startup-db-retry",
        )
    tracker_task = asyncio.create_task(
        _start_tracker_when_ready(db_ready, settings.environment),
        name="price-tracker-supervisor",
    )
    push_task = None
    if settings.firebase_project_id and settings.environment.lower() != "test":
        push_task = asyncio.create_task(
            notification_service.run_worker(db_ready, settings.firebase_project_id), name="push-notifications"
        )
    try:
        yield
    finally:
        await stop_worker(retry_task)
        await stop_worker(tracker_task)
        await stop_worker(push_task)
        dispose_engine()


def create_app() -> FastAPI:
    settings = get_settings()
    app = FastAPI(
        title=settings.app_name,
        version="1.0.0",
        lifespan=lifespan,
        docs_url=None if settings.is_production else "/docs",
        redoc_url=None if settings.is_production else "/redoc",
        openapi_url=None if settings.is_production else "/openapi.json",
    )

    app.add_middleware(RequestContextMiddleware)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins_list,
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
        expose_headers=["X-Checksum-SHA256", "X-Request-ID"],
    )

    register_exception_handlers(app)
    app.include_router(api_router, prefix=settings.api_v1_prefix)

    @app.get("/health", tags=["health"])
    def health() -> dict:
        database_ok = True
        try:
            session = get_sessionmaker()()
            try:
                session.execute(text("SELECT 1"))
            finally:
                session.close()
        except Exception:  # noqa: BLE001 - report status, never leak details
            database_ok = False
        return {
            "status": "ok" if database_ok else "degraded",
            "database": "ok" if database_ok else "unavailable",
            "environment": settings.environment,
            "time": utcnow(),
        }

    return app


app = create_app()
