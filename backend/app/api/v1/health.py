import asyncio
from pathlib import Path
from typing import Literal

from alembic.script import ScriptDirectory
from asyncpg import PostgresError
from fastapi import APIRouter, Response
from pydantic import BaseModel, ConfigDict
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError

from app.api.v1.deps import Database

router = APIRouter()
SCHEMA_HEAD = ScriptDirectory(
    str(Path(__file__).resolve().parents[3] / "alembic")
).get_current_head()
if SCHEMA_HEAD is None:
    raise RuntimeError("No database migration found")


class Health(BaseModel):
    model_config = ConfigDict(strict=True, extra="forbid")
    status: Literal["ok", "unavailable"]
    database: Literal["ready", "unavailable"]


@router.get("/health", responses={503: {"model": Health}})
async def health(db: Database, response: Response) -> Health:
    response.headers["Cache-Control"] = "no-store"
    try:
        async with asyncio.timeout(4):
            revision = (
                await db.execute(text("SELECT version_num FROM alembic_version"))
            ).scalar_one_or_none()
            ready = revision == SCHEMA_HEAD
    except (SQLAlchemyError, PostgresError, OSError, TimeoutError):
        ready = False
    if not ready:
        response.status_code = 503
        return Health(status="unavailable", database="unavailable")
    return Health(status="ok", database="ready")
