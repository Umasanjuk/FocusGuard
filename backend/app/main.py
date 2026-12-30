import asyncio
from contextlib import asynccontextmanager, suppress

from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.ext.asyncio import async_sessionmaker

from app.api.v1.router import router
from app.core.config import Settings
from app.core.database import build_engine
from app.core.security import Security
from app.schemas.auth import ImmutableProfileError
from app.schemas.sync import SyncConflict, SyncForbidden
from app.services.auth_service import InvalidCredentials, InvalidZone, RegistrationConflict
from app.services.quiz_provider import provider_for
from app.services.quotas import UploadSlots, maintain, sweep, throttle


def create_app(settings: Settings | None = None) -> FastAPI:
    config = settings or Settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        app.state.config = config
        app.state.quiz_provider = provider_for(config)
        app.state.security = Security(config)
        engine = build_engine(config)
        app.state.sessions = async_sessionmaker(engine, expire_on_commit=False)
        try:
            with suppress(SQLAlchemyError, OSError, TimeoutError):
                await sweep(app.state.sessions)
            task = asyncio.create_task(maintain(app.state.sessions))
            try:
                yield
            finally:
                task.cancel()
                with suppress(asyncio.CancelledError):
                    await task
        finally:
            await engine.dispose()

    app = FastAPI(
        title="FocusGuard",
        version="0.1.0",
        lifespan=lifespan,
        docs_url="/api/v1/docs",
        redoc_url="/api/v1/redoc",
        openapi_url="/api/v1/openapi.json",
        swagger_ui_oauth2_redirect_url=None,
    )
    app.add_middleware(UploadSlots)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=config.cors_origins,
        allow_methods=["GET", "POST", "PATCH"],
        allow_headers=["Authorization", "Content-Type"],
    )

    @app.exception_handler(SQLAlchemyError)
    async def database_failure(request: Request, exc: SQLAlchemyError) -> JSONResponse:
        return JSONResponse(status_code=503, content={"detail": "Database unavailable"})

    @app.middleware("http")
    async def protect_private_responses(request: Request, call_next) -> Response:
        path = request.url.path.rstrip("/")
        if request.method == "POST" and (
            path.startswith("/api/v1/auth/") or path == "/api/v1/study-notes/upload"
        ):
            try:
                await throttle(request, "auth" if "/auth/" in path else "upload")
            except HTTPException as exc:
                return JSONResponse(
                    {"detail": exc.detail},
                    status_code=exc.status_code,
                    headers={**(exc.headers or {}), "Cache-Control": "no-store"},
                )
            except (SQLAlchemyError, OSError, TimeoutError):
                return JSONResponse(
                    {"detail": "Database unavailable"},
                    status_code=503,
                    headers={"Cache-Control": "no-store"},
                )
        response = await call_next(request)
        if request.url.path.startswith(
            (
                "/api/v1/auth/",
                "/api/v1/profile/",
                "/api/v1/sync/",
                "/api/v1/study-notes",
                "/api/v1/analytics/",
                "/api/v1/rules/",
            )
        ):
            response.headers["Cache-Control"] = "no-store"
        return response

    @app.exception_handler(InvalidCredentials)
    async def invalid_credentials(request: Request, exc: InvalidCredentials) -> JSONResponse:
        return JSONResponse(
            status_code=401,
            content={"detail": "Invalid credentials"},
            headers={"WWW-Authenticate": "Bearer"},
        )

    @app.exception_handler(RegistrationConflict)
    async def conflict(request: Request, exc: RegistrationConflict) -> JSONResponse:
        return JSONResponse(status_code=409, content={"detail": "Account already registered"})

    @app.exception_handler(ImmutableProfileError)
    async def forbidden(request: Request, exc: ImmutableProfileError) -> JSONResponse:
        return JSONResponse(status_code=403, content={"detail": "Profile field is immutable"})

    @app.exception_handler(InvalidZone)
    async def invalid_zone(request: Request, exc: InvalidZone) -> JSONResponse:
        return JSONResponse(status_code=422, content={"detail": "Invalid timezone"})

    @app.exception_handler(RequestValidationError)
    async def invalid_request(request: Request, exc: RequestValidationError) -> JSONResponse:
        # Avoid echoing request bodies, passwords or tokens in validation errors.
        errors = [
            {"loc": error["loc"], "type": error["type"], "msg": error["msg"]}
            for error in exc.errors()
        ]
        return JSONResponse(status_code=422, content={"detail": errors})

    @app.exception_handler(SyncForbidden)
    async def sync_forbidden(request: Request, exc: SyncForbidden) -> JSONResponse:
        return JSONResponse(status_code=403, content={"detail": "Forbidden sync operation"})

    @app.exception_handler(SyncConflict)
    async def sync_conflict(request: Request, exc: SyncConflict) -> JSONResponse:
        return JSONResponse(status_code=409, content={"detail": str(exc)})

    app.include_router(router)
    return app
