from fastapi import APIRouter, Request
from jwt import InvalidTokenError

from app.schemas.auth import Login, Refresh, Register, TokenPair
from app.services.quotas import throttle

from .deps import Auth

router = APIRouter(prefix="/auth", tags=["Authentication"])


@router.post("/register", status_code=201, responses={409: {"description": "Account conflict"}})
async def register(request: Request, data: Register, service: Auth) -> TokenPair:
    await throttle(request, "auth", data.email)
    return await service.register(data)


@router.post("/login", responses={401: {"description": "Invalid credentials"}})
async def login(request: Request, data: Login, service: Auth) -> TokenPair:
    await throttle(request, "auth", data.email)
    return await service.login(data)


@router.post("/refresh", responses={401: {"description": "Invalid or reused refresh token"}})
async def refresh(request: Request, data: Refresh, service: Auth) -> TokenPair:
    try:
        owner, _ = service.security.verify_token(data.refresh_token.get_secret_value(), "refresh")
    except (InvalidTokenError, ValueError):
        # Preserve the existing reuse checks for expired or invalid tokens.
        pass
    else:
        await throttle(request, "auth", str(owner))
    return await service.rotate(data.refresh_token.get_secret_value())
