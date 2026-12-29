from fastapi import APIRouter

from app.schemas.auth import Profile, ProfilePatch

from .deps import Auth, CurrentUser

router = APIRouter(
    prefix="/profile", tags=["Profile"], responses={401: {"description": "Unauthorized"}}
)


@router.get("/me")
async def me(service: Auth, user: CurrentUser) -> Profile:
    return service.profile(user)


@router.patch("/me", responses={403: {"description": "Immutable profile field"}})
async def patch(data: ProfilePatch, service: Auth, user: CurrentUser) -> Profile:
    return await service.patch(user, data)
