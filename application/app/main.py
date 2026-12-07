"""ATLAS demonstration workload.

A deliberately small API: the product of ATLAS is the supply-chain pipeline that builds,
scans, signs and admits this image, not the API itself.
"""

from __future__ import annotations

import logging
import time
import uuid
from collections.abc import Awaitable, Callable

from fastapi import FastAPI, Request, Response

from app.config import Settings
from app.logging_config import configure_logging

logger = logging.getLogger("atlas.api")

_SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Cache-Control": "no-store",
    "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
}


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or Settings.from_env()
    configure_logging(settings.log_level)
    started_at = time.monotonic()

    app = FastAPI(
        title=settings.app_name,
        version=settings.version,
        docs_url="/docs" if settings.docs_enabled else None,
        redoc_url=None,
        openapi_url="/openapi.json" if settings.docs_enabled else None,
    )

    @app.middleware("http")
    async def request_context(
        request: Request, call_next: Callable[[Request], Awaitable[Response]]
    ) -> Response:
        # Accept a caller-supplied ID only if it is a well-formed UUID (no log injection).
        incoming = request.headers.get("x-request-id", "")
        try:
            request_id = str(uuid.UUID(incoming))
        except ValueError:
            request_id = str(uuid.uuid4())

        start = time.perf_counter()
        try:
            response = await call_next(request)
        except Exception:
            logger.exception("unhandled error", extra={"request_id": request_id, "path": request.url.path})
            raise
        duration_ms = round((time.perf_counter() - start) * 1000, 2)

        response.headers["X-Request-ID"] = request_id
        response.headers.update(_SECURITY_HEADERS)
        logger.info(
            "request",
            extra={
                "request_id": request_id,
                "method": request.method,
                "path": request.url.path,
                "status": response.status_code,
                "duration_ms": duration_ms,
            },
        )
        return response

    @app.get("/")
    def root() -> dict[str, str]:
        return {"service": settings.app_name, "message": "ATLAS demonstration workload"}

    @app.get("/health")
    def health() -> dict[str, str]:
        # Liveness only: no dependency checks, so it cannot cascade failures.
        return {"status": "ok"}

    @app.get("/version")
    def version() -> dict[str, str]:
        return {
            "version": settings.version,
            "git_commit": settings.git_commit,
            "build_date": settings.build_date,
        }

    @app.get("/api/status")
    def status() -> dict[str, object]:
        return {
            "service": settings.app_name,
            "status": "operational",
            "environment": settings.environment,
            "version": settings.version,
            "uptime_seconds": round(time.monotonic() - started_at, 1),
        }

    logger.info(
        "application configured",
        extra={"environment": settings.environment, "version": settings.version, "docs": settings.docs_enabled},
    )
    return app


app = create_app()
