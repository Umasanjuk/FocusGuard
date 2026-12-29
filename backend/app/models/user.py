from datetime import datetime
from uuid import UUID

from sqlalchemy import CheckConstraint as Check
from sqlalchemy import ForeignKey, Index, func, text
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Created, Registry


class UserProfile(Created, Base):
    __tablename__ = "user_profile"
    sync_cursor: Mapped[datetime] = mapped_column(server_default=func.now())
    full_name: Mapped[bytes]
    email: Mapped[bytes]
    phone_number: Mapped[bytes]
    email_digest: Mapped[bytes | None] = mapped_column(unique=True)
    password_hash: Mapped[str | None]
    age: Mapped[int]
    protection_mode: Mapped[str]
    timezone: Mapped[str] = mapped_column(server_default="UTC")
    is_onboarding_complete: Mapped[bool] = mapped_column(server_default="false")
    remind: Mapped[bool] = mapped_column(server_default="false")
    bedtime_start: Mapped[int | None]
    bedtime_end: Mapped[int | None]
    constraints = (
        Check(
            "(email_digest IS NULL AND password_hash IS NULL) OR (email_digest IS NOT NULL AND octet_length(email_digest)=32 AND password_hash IS NOT NULL AND is_onboarding_complete)",
            name="credentials",
        ),
        Check("age BETWEEN 5 AND 120", name="age"),
        Check(
            "protection_mode=CASE WHEN age<30 THEN 'COGNITIVE_FRICTION' ELSE 'GENTLE_WELLNESS' END",
            name="mode",
        ),
        Check(
            "num_nonnulls(bedtime_start,bedtime_end)=0 OR (num_nonnulls(bedtime_start,bedtime_end)=2 AND bedtime_start BETWEEN 0 AND 1439 AND bedtime_end BETWEEN 0 AND 1439 AND bedtime_start<>bedtime_end)",
            name="bedtime",
        ),
    )


class RefreshToken(Created, Registry):
    __tablename__ = "refresh_tokens"
    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    family_id: Mapped[UUID]
    token_hash: Mapped[bytes] = mapped_column(unique=True)
    expires_at: Mapped[datetime]
    revoked_at: Mapped[datetime | None]
    __table_args__ = (
        Check("octet_length(token_hash)=32", name="hash_length"),
        Check("expires_at>created_at", name="expiry"),
        Index(
            "uq_refresh_active_family",
            "family_id",
            unique=True,
            postgresql_where=text("revoked_at IS NULL"),
        ),
        Index("ix_refresh_family_owner", "user_id", "family_id"),
    )
