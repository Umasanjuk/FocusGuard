from datetime import date, datetime
from uuid import UUID

from sqlalchemy import BigInteger, ForeignKey, ForeignKeyConstraint, Index, UniqueConstraint, func
from sqlalchemy import CheckConstraint as Check
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Synced


class DailyUsageLog(Synced, Base):
    __tablename__ = "daily_usage_logs"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    package_name: Mapped[str]
    usage_date: Mapped[date]
    used_seconds: Mapped[int] = mapped_column(server_default="0")
    used_remainder_ms: Mapped[int] = mapped_column(server_default="0")
    overrun_ms: Mapped[int] = mapped_column(BigInteger, server_default="0")
    is_partial: Mapped[bool] = mapped_column(server_default="false")
    pending_question_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("question_bank.id", ondelete="RESTRICT")
    )
    pending_attempt_id: Mapped[UUID | None] = mapped_column(unique=True)
    cooldown_elapsed_ms: Mapped[int | None] = mapped_column(BigInteger)
    cooldown_boot: Mapped[int | None]
    cooldown_until_utc: Mapped[datetime | None]
    granted_extension_seconds: Mapped[int] = mapped_column(server_default="0")
    extensions_count: Mapped[int] = mapped_column(server_default="0")
    lives_remaining: Mapped[int] = mapped_column(server_default="3")
    is_hard_locked: Mapped[bool] = mapped_column(server_default="false")
    constraints = (
        Index("ix_daily_usage_logs_cursor", "user_id", "server_updated_at"),
        ForeignKeyConstraint(
            ["user_id", "package_name"],
            ["app_limits.user_id", "app_limits.package_name"],
            ondelete="RESTRICT",
        ),
        UniqueConstraint("user_id", "package_name", "usage_date"),
        Check(
            "used_seconds>=0 AND used_remainder_ms BETWEEN 0 AND 999 AND overrun_ms>=0 AND granted_extension_seconds>=0 AND extensions_count>=0",
            name="counters",
        ),
        Check(
            "lives_remaining BETWEEN 0 AND 3 AND is_hard_locked=(lives_remaining=0)", name="lock"
        ),
        Check("(pending_question_id IS NULL)=(pending_attempt_id IS NULL)", name="offer"),
        Check(
            "cooldown_elapsed_ms IS NULL AND cooldown_boot IS NULL",
            name="cooldown",
        ),
        Index("idx_daily_usage_lookup", "user_id", "usage_date", "package_name"),
    )


class UnlockAttempt(Synced, Base):
    __tablename__ = "unlock_attempts"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    package_name: Mapped[str]
    usage_date: Mapped[date]
    question_id: Mapped[UUID] = mapped_column(ForeignKey("question_bank.id", ondelete="RESTRICT"))
    selected_option: Mapped[str]
    is_correct: Mapped[bool]
    extension_granted_minutes: Mapped[int] = mapped_column(server_default="0")
    lives_after_attempt: Mapped[int]
    attempted_ms: Mapped[int] = mapped_column(BigInteger)
    elapsed_ms: Mapped[int] = mapped_column(BigInteger)
    boot_count: Mapped[int]
    attempted_at: Mapped[datetime] = mapped_column(server_default=func.now())
    constraints = (
        Index("ix_unlock_attempts_cursor", "user_id", "server_updated_at"),
        ForeignKeyConstraint(
            ["user_id", "package_name", "usage_date"],
            [
                "daily_usage_logs.user_id",
                "daily_usage_logs.package_name",
                "daily_usage_logs.usage_date",
            ],
            ondelete="RESTRICT",
        ),
        Check(
            "selected_option IN ('A','B','C','D') AND lives_after_attempt BETWEEN 0 AND 3 AND attempted_ms>=0 AND elapsed_ms>=0",
            name="attempt",
        ),
        Check(
            "(is_correct AND extension_granted_minutes IN (5,10)) OR (NOT is_correct AND extension_granted_minutes=0)",
            name="award",
        ),
        Index("idx_unlock_attempts_history", "user_id", "usage_date", "package_name"),
    )
