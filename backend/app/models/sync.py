from uuid import UUID

from sqlalchemy import CheckConstraint, ForeignKey, Index
from sqlalchemy.orm import Mapped, mapped_column

from .base import Registry


class SyncIdentity(Registry):
    """Canonical UUIDs and durable aliases share one namespace."""

    __tablename__ = "sync_identities"
    client_id: Mapped[UUID] = mapped_column(primary_key=True)
    canonical_id: Mapped[UUID]
    user_id: Mapped[UUID] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    entity: Mapped[str]
    __table_args__ = (
        CheckConstraint(
            "entity IN ('app_limits','focus_schedules','schedule_apps','daily_usage_logs','unlock_attempts','study_sessions')",
            name="entity",
        ),
        Index("ix_sync_identity_owner", "user_id", "canonical_id"),
    )
