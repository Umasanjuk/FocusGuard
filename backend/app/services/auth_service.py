from datetime import UTC, datetime
from uuid import UUID, uuid4

from jwt import InvalidTokenError
from sqlalchemy import select, text, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.security import ACCESS_TTL, REFRESH_TTL, Security, token_hash
from app.models import RefreshToken, UserProfile
from app.schemas.auth import (
    ImmutableProfileError,
    Login,
    Profile,
    ProfilePatch,
    Register,
    TokenPair,
)


class InvalidCredentials(Exception):
    pass


class RegistrationConflict(Exception):
    pass


class InvalidZone(Exception):
    pass


class AuthService:
    def __init__(self, db: AsyncSession, security: Security):
        self.db = db
        self.security = security

    def _issue(self, user_id: UUID, family: UUID) -> TokenPair:
        now = datetime.now(UTC)
        expires = now + REFRESH_TTL
        raw = self.security.sign(user_id, family, "refresh", expires)
        self.db.add(
            RefreshToken(
                id=uuid4(),
                user_id=user_id,
                family_id=family,
                token_hash=token_hash(raw),
                expires_at=expires,
            )
        )
        return TokenPair(
            profile_id=user_id,
            access_token=self.security.sign(user_id, family, "access", now + ACCESS_TTL),
            refresh_token=raw,
            expires_in=int(ACCESS_TTL.total_seconds()),
        )

    async def _validate_zone(self, zone: str) -> None:
        # PostgreSQL and the Python host may ship different tzdata versions.

        valid = await self.db.scalar(
            text("SELECT EXISTS (SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name=:zone)"),
            {"zone": zone},
        )
        if not valid:
            raise InvalidZone

    async def register(self, data: Register) -> TokenPair:
        owner = data.profile_id or uuid4()
        password_hash = await self.security.hash_password(data.password.get_secret_value())
        await self._validate_zone(data.timezone)
        user = UserProfile(
            id=owner,
            age=data.age,
            timezone=data.timezone,
            protection_mode="COGNITIVE_FRICTION" if data.age < 30 else "GENTLE_WELLNESS",
            is_onboarding_complete=True,
            password_hash=password_hash,
            email_digest=self.security.digest(data.email),
            full_name=self.security.seal(owner, "full_name", data.full_name),
            email=self.security.seal(owner, "email", data.email),
            phone_number=self.security.seal(owner, "phone_number", data.phone_number),
        )
        self.db.add(user)
        try:
            await self.db.flush()
        except IntegrityError as exc:
            await self.db.rollback()
            if getattr(exc.orig, "sqlstate", None) == "23505":
                raise RegistrationConflict from exc
            raise
        pair = self._issue(owner, uuid4())
        await self.db.commit()
        return pair

    async def login(self, data: Login) -> TokenPair:
        row = (
            await self.db.execute(
                select(UserProfile.id, UserProfile.password_hash).where(
                    UserProfile.email_digest == self.security.digest(data.email)
                )
            )
        ).one_or_none()
        # Release the database connection while the bounded Argon2 worker runs.
        await self.db.rollback()
        valid = await self.security.verify_password(
            row.password_hash if row else None, data.password.get_secret_value()
        )
        if not valid or row is None:
            raise InvalidCredentials
        pair = self._issue(row.id, uuid4())
        await self.db.commit()
        return pair

    async def rotate(self, raw: str) -> TokenPair:
        digest = token_hash(raw)
        # Lock a stable parent before reading the token state. A replay and a
        # simultaneous successor rotation must observe each other's commits.
        owner = await self.db.scalar(
            select(UserProfile.id)
            .where(
                UserProfile.id
                == select(RefreshToken.user_id)
                .where(RefreshToken.token_hash == digest)
                .scalar_subquery()
            )
            .with_for_update()
        )
        if owner is None:
            raise InvalidCredentials
        token = await self.db.scalar(select(RefreshToken).where(RefreshToken.token_hash == digest))
        if token is None:
            raise InvalidCredentials
        now = datetime.now(UTC)
        if token.revoked_at is not None:
            await self.db.execute(
                update(RefreshToken)
                .where(
                    RefreshToken.user_id == owner,
                    RefreshToken.family_id == token.family_id,
                    RefreshToken.revoked_at.is_(None),
                )
                .values(revoked_at=now)
            )
            # Persist revocation before the error response closes the request session.
            await self.db.commit()
            raise InvalidCredentials
        try:
            identity = self.security.verify_token(raw, "refresh")
        except (InvalidTokenError, ValueError) as exc:
            raise InvalidCredentials from exc
        if identity != (owner, token.family_id) or token.expires_at <= now:
            raise InvalidCredentials
        token.revoked_at = now
        await self.db.flush()
        pair = self._issue(owner, token.family_id)
        await self.db.commit()
        return pair

    async def authenticate(self, raw: str) -> UserProfile:
        try:
            user_id, family = self.security.verify_token(raw, "access")
        except (InvalidTokenError, ValueError) as exc:
            raise InvalidCredentials from exc
        user = await self.db.scalar(
            select(UserProfile)
            .join(RefreshToken)
            .where(
                UserProfile.id == user_id,
                RefreshToken.family_id == family,
                RefreshToken.revoked_at.is_(None),
                RefreshToken.expires_at > datetime.now(UTC),
            )
        )
        if user is None:
            raise InvalidCredentials
        return user

    def profile(self, user: UserProfile) -> Profile:
        return Profile(
            id=user.id,
            age=user.age,
            timezone=user.timezone,
            is_onboarding_complete=user.is_onboarding_complete,
            protection_mode=user.protection_mode,
            full_name=self.security.reveal(user.id, "full_name", user.full_name),
            email=self.security.reveal(user.id, "email", user.email),
            phone_number=self.security.reveal(user.id, "phone_number", user.phone_number),
        )

    async def patch(self, user: UserProfile, data: ProfilePatch) -> Profile:
        if data.model_fields_set - {"full_name", "phone_number", "timezone"}:
            raise ImmutableProfileError
        if data.timezone is not None:
            await self._validate_zone(data.timezone)
            user.timezone = data.timezone
        if data.full_name is not None:
            user.full_name = self.security.seal(user.id, "full_name", data.full_name)
        if data.phone_number is not None:
            user.phone_number = self.security.seal(user.id, "phone_number", data.phone_number)
        result = self.profile(user)
        await self.db.commit()
        return result
