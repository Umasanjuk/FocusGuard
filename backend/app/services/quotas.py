"""Fixed UTC windows. PostgreSQL arbitrates reservations across all workers."""

import asyncio
import logging
import math
from datetime import UTC, datetime, timedelta

from fastapi import HTTPException, Request
from sqlalchemy import delete, func, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.exc import SQLAlchemyError

from app.models import QuotaBucket, StudyDocument


async def charge(db, security, limits):
    now = await db.scalar(select(func.clock_timestamp()))
    for label, window, maximum, units in limits:
        end = (int(now.timestamp()) // window + 1) * window
        key = security.digest(f"quota:v1:{end}:{window}:{label}")
        blocked = HTTPException(
            429,
            "Request limit reached",
            headers={"Retry-After": str(max(1, math.ceil(end - now.timestamp())))},
        )
        if units > maximum:
            raise blocked
        stmt = (
            insert(QuotaBucket)
            .values(key=key, used=units, expires_at=datetime.fromtimestamp(end, UTC))
            .on_conflict_do_update(
                index_elements=[QuotaBucket.key],
                set_={"used": QuotaBucket.used + units},
                where=QuotaBucket.used <= maximum - units,
            )
            .returning(QuotaBucket.used)
        )
        if await db.scalar(stmt) is None:
            raise blocked


async def throttle(request: Request, action: str, user: str | None = None):
    state = request.app.state
    kind = "user" if user is not None else "ip"
    subject = user if user is not None else (request.client.host if request.client else "unknown")
    scope = f"{action}_{kind}"
    limits = [
        (f"{scope}:{subject}", duration, getattr(state.config, f"{scope}_{period}"), 1)
        for period, duration in (("minute", 60), ("day", 86400))
    ]
    # Persist attempts even when authentication subsequently fails.
    async with state.sessions.begin() as db:
        await charge(db, state.security, limits)


async def reserve_upload(db, state):
    config = state.config
    limits = [("uploads", 86400, config.upload_global_day, 1)]
    if not config.mock_llm:
        # Reserve the worst case for both attempts. No refund on ambiguous failures.
        limits.append(("ai-cents", 86400, config.ai_daily_cents, config.ai_attempt_cents * 2))
    await charge(db, state.security, limits)


async def sweep(sessions):
    async with sessions.begin() as db:
        await db.execute(
            update(StudyDocument)
            .where(
                StudyDocument.status == "PROCESSING",
                StudyDocument.created_at < func.now() - timedelta(minutes=10),
            )
            .values(
                status="FAILED",
                failure_reason="Processing interrupted. Please retry by uploading again.",
                updated_at=func.now(),
            )
        )
        await db.execute(delete(QuotaBucket).where(QuotaBucket.expires_at <= func.now()))


async def maintain(sessions):
    while True:
        await asyncio.sleep(60)
        try:
            await sweep(sessions)
        except (SQLAlchemyError, OSError, TimeoutError):
            logging.getLogger(__name__).warning("Maintenance unavailable, retrying in 60 seconds")


class UploadSlots:
    """Hold capacity through response background work, including disconnects."""

    def __init__(self, app):
        self.app = app
        self.slots = asyncio.Semaphore(2)

    async def __call__(self, scope, receive, send):
        if (
            scope["type"] != "http"
            or scope["method"] != "POST"
            or scope["path"].rstrip("/") != "/api/v1/study-notes/upload"
        ):
            return await self.app(scope, receive, send)
        if self.slots.locked():
            from starlette.responses import JSONResponse

            return await JSONResponse(
                {"detail": "Upload capacity reached"},
                status_code=429,
                headers={"Retry-After": "15", "Cache-Control": "no-store"},
            )(scope, receive, send)
        async with self.slots:
            return await self.app(scope, receive, send)
