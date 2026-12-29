from fastapi import APIRouter

from app.schemas.auth import Login, Refresh, Register, TokenPair

from .deps import Auth

router = APIRouter(prefix="/auth", tags=["Authentication"])


@router.post("/register", status_code=201, responses={409: {"description": "Account conflict"}})
async def register(data: Register, service: Auth) -> TokenPair:
    return await service.register(data)


@router.post("/login", responses={401: {"description": "Invalid credentials"}})
async def login(data: Login, service: Auth) -> TokenPair:
    return await service.login(data)


@router.post("/refresh", responses={401: {"description": "Invalid or reused refresh token"}})
async def refresh(data: Refresh, service: Auth) -> TokenPair:
    return await service.rotate(data.refresh_token.get_secret_value())
