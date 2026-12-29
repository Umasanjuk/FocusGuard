from datetime import date, time
from uuid import UUID

from sqlalchemy import ARRAY, BigInteger, ForeignKey, Index, String, UniqueConstraint
from sqlalchemy import CheckConstraint as Check
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Created, Rule


class AppLimit(Rule, Created, Base):
    __tablename__ = "app_limits"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    package_name: Mapped[str]
    domains: Mapped[list[str]] = mapped_column(ARRAY(String), server_default="{}")
    app_label: Mapped[str]
    daily_limit_minutes: Mapped[int]
    extension_minutes: Mapped[int] = mapped_column(server_default="5")
    max_daily_lives: Mapped[int] = mapped_column(server_default="3")
    cooldown_seconds: Mapped[int] = mapped_column(server_default="30")
    tracking_since_ms: Mapped[int] = mapped_column(BigInteger, server_default="0")
    observed_until_ms: Mapped[int] = mapped_column(BigInteger, server_default="0")
    next_date: Mapped[date | None]
    next_minutes: Mapped[int | None]
    next_extension: Mapped[int | None]
    next_active: Mapped[bool | None]
    is_active: Mapped[bool] = mapped_column(server_default="true")
    constraints = (
        Index("ix_app_limits_cursor", "user_id", "server_updated_at"),
        UniqueConstraint("user_id", "package_name"),
        Check("btrim(package_name)<>'' AND btrim(app_label)<>''", name="names"),
        Check(
            "daily_limit_minutes BETWEEN 1 AND 1440 AND extension_minutes IN (5,10) AND max_daily_lives=3 AND cooldown_seconds=30",
            name="policy",
        ),
        Check("tracking_since_ms>=0 AND observed_until_ms>=0", name="checkpoints"),
        Check(
            "num_nonnulls(next_date,next_minutes,next_extension,next_active) IN (0,4) AND (next_minutes IS NULL OR next_minutes BETWEEN 1 AND 1440) AND (next_extension IS NULL OR next_extension IN (5,10))",
            name="next",
        ),
        Index("idx_app_limits_active", "user_id", "is_active", "package_name"),
    )


class FocusSchedule(Rule, Created, Base):
    __tablename__ = "focus_schedules"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    title: Mapped[str]
    start_time_hhmm: Mapped[time]
    end_time_hhmm: Mapped[time]
    days_of_week: Mapped[str]
    strict_lock: Mapped[bool] = mapped_column(server_default="true")
    is_enabled: Mapped[bool] = mapped_column(server_default="true")
    constraints = (
        Index("ix_focus_schedules_cursor", "user_id", "server_updated_at"),
        Check("days_of_week ~ '^[1-7](,[1-7])*$'", name="days"),
        Check(
            "start_time_hhmm<>end_time_hhmm AND extract(second FROM start_time_hhmm)=0 AND extract(second FROM end_time_hhmm)=0 AND extract(hour FROM start_time_hhmm)<24 AND extract(hour FROM end_time_hhmm)<24",
            name="times",
        ),
    )


class ScheduleApp(Rule, Base):
    __tablename__ = "schedule_apps"
    schedule_id: Mapped[UUID] = mapped_column(ForeignKey("focus_schedules.id", ondelete="CASCADE"))
    limit_id: Mapped[UUID] = mapped_column(ForeignKey("app_limits.id", ondelete="CASCADE"))
    constraints = (
        Index("ix_schedule_apps_cursor", "schedule_id", "server_updated_at"),
        UniqueConstraint("schedule_id", "limit_id"),
    )
