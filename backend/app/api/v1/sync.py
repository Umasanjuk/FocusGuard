from typing import Annotated

from fastapi import APIRouter, Depends, Query
from pydantic import AwareDatetime

from app.schemas.sync import Delta, Push, Receipt
from app.services.sync_service import SyncService

from .deps import CurrentUser, Database

router = APIRouter(prefix="/sync", tags=["Sync"], responses={401: {"description": "Unauthorized"}})


async def sync_service(db: Database, user: CurrentUser) -> SyncService:
    return SyncService(db, user)


Service = Annotated[SyncService, Depends(sync_service)]


@router.post(
    "/push",
    responses={
        403: {"description": "Forbidden ownership or ledger mutation"},
        409: {"description": "Conflicting batch"},
    },
)
async def push(batch: Push, service: Service) -> Receipt:
    return await service.push(batch)


@router.get("/pull", response_model_exclude_none=True)
async def pull(
    service: Service,
    since: AwareDatetime | None = None,
    limit: Annotated[int, Query(ge=1, le=200)] = 200,
) -> Delta:
    return await service.pull(since, limit)
