import hashlib
import hmac
import secrets
from datetime import UTC, datetime, timedelta
from typing import Literal
from uuid import UUID, uuid4

import jwt
from anyio import CapacityLimiter, to_thread
from argon2 import PasswordHasher, Type
from argon2.exceptions import InvalidHashError, VerificationError
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from app.core.config import Settings

ACCESS_TTL = timedelta(minutes=15)
REFRESH_TTL = timedelta(days=30)
ISSUER = "focusguard"
AUDIENCE = "focusguard-api"


def token_hash(raw: str) -> bytes:
    return hashlib.sha256(raw.encode()).digest()


class Security:
    def __init__(self, settings: Settings):
        self._contacts = AESGCM(bytes.fromhex(settings.contact_encryption_key.get_secret_value()))
        self._lookup = bytes.fromhex(settings.email_lookup_key.get_secret_value())
        self._signing = bytes.fromhex(settings.jwt_signing_key.get_secret_value())
        self._hasher = PasswordHasher(type=Type.ID)
        self._pool = CapacityLimiter(4)
        self._dummy = self._hasher.hash(secrets.token_urlsafe(32))

    def digest(self, email: str) -> bytes:
        return hmac.digest(self._lookup, email.strip().lower().encode(), "sha256")

    def seal(self, owner: UUID, field: str, value: str) -> bytes:
        nonce = secrets.token_bytes(12)
        aad = f"focusguard.v1:{owner}:{field}".encode()
        return b"\x01" + nonce + self._contacts.encrypt(nonce, value.encode(), aad)

    def reveal(self, owner: UUID, field: str, data: bytes) -> str:
        if data[:1] != b"\x01":
            raise ValueError("Unsupported contact format")
        aad = f"focusguard.v1:{owner}:{field}".encode()
        return self._contacts.decrypt(data[1:13], data[13:], aad).decode()

    async def hash_password(self, password: str) -> str:
        return await to_thread.run_sync(self._hasher.hash, password, limiter=self._pool)

    async def verify_password(self, encoded: str | None, password: str) -> bool:
        try:
            valid = await to_thread.run_sync(
                self._hasher.verify, encoded or self._dummy, password, limiter=self._pool
            )
        except (VerificationError, InvalidHashError):
            return False
        return valid and encoded is not None

    def sign(
        self, user: UUID, family: UUID, kind: Literal["access", "refresh"], expires: datetime
    ) -> str:
        return jwt.encode(
            {
                "iss": ISSUER,
                "aud": AUDIENCE,
                "sub": str(user),
                "sid": str(family),
                "jti": str(uuid4()),
                "kind": kind,
                "iat": datetime.now(UTC),
                "exp": expires,
            },
            self._signing,
            algorithm="HS256",
        )

    def verify_token(self, raw: str, kind: Literal["access", "refresh"]) -> tuple[UUID, UUID]:
        claims = jwt.decode(
            raw,
            self._signing,
            algorithms=["HS256"],
            audience=AUDIENCE,
            issuer=ISSUER,
            options={"require": ["iss", "aud", "sub", "sid", "iat", "exp", "kind", "jti"]},
        )
        if claims["kind"] != kind:
            raise jwt.InvalidTokenError("Wrong token type")
        return UUID(claims["sub"]), UUID(claims["sid"])
