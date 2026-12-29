from collections.abc import AsyncIterator
from typing import Annotated

from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import UserProfile
from app.services.auth_service import AuthService, InvalidCredentials


async def session(request: Request) -> AsyncIterator[AsyncSession]:
    async with request.app.state.sessions() as db:
        yield db


Database = Annotated[AsyncSession, Depends(session)]


async def auth(request: Request, db: Database) -> AuthService:
    return AuthService(db, request.app.state.security)


Auth = Annotated[AuthService, Depends(auth)]
Bearer = Annotated[HTTPAuthorizationCredentials | None, Depends(HTTPBearer(auto_error=False))]


async def current_user(service: Auth, bearer: Bearer) -> UserProfile:
    if not bearer:
        raise InvalidCredentials
    return await service.authenticate(bearer.credentials)


CurrentUser = Annotated[UserProfile, Depends(current_user)]
