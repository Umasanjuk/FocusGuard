from uuid import UUID

from sqlalchemy import BigInteger, CheckConstraint, ForeignKey, Index
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Synced


class StudySession(Synced, Base):
    __tablename__ = "study_sessions"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    status: Mapped[str]
    subject_tag: Mapped[str]
    mode_id: Mapped[str]
    preset: Mapped[str]
    timing_integrity: Mapped[str]
    focus_minutes: Mapped[int]
    cycles: Mapped[int]
    break_minutes: Mapped[int]
    planned_focus_seconds: Mapped[int]
    actual_focus_seconds: Mapped[int]
    distraction_strikes: Mapped[int]
    recall_total: Mapped[int]
    recall_correct: Mapped[int]
    strike_tracking_available: Mapped[bool]
    started_at_utc_ms: Mapped[int] = mapped_column(BigInteger)
    ended_at_utc_ms: Mapped[int] = mapped_column(BigInteger)
    constraints = (
        Index("ix_study_sessions_cursor", "user_id", "server_updated_at"),
        CheckConstraint(
            "status IN ('COMPLETED','ABANDONED') AND timing_integrity IN ('MONOTONIC','UNVERIFIED')",
            name="terminal",
        ),
        CheckConstraint(
            "focus_minutes BETWEEN 5 AND 180 AND cycles BETWEEN 1 AND 8 AND break_minutes BETWEEN 0 AND 60 AND planned_focus_seconds=focus_minutes*60*cycles AND actual_focus_seconds BETWEEN 0 AND planned_focus_seconds AND started_at_utc_ms>=0 AND ended_at_utc_ms>=started_at_utc_ms AND ended_at_utc_ms-started_at_utc_ms+5000>=actual_focus_seconds::bigint*1000",
            name="duration",
        ),
        CheckConstraint(
            "recall_correct BETWEEN 0 AND recall_total AND recall_total BETWEEN 0 AND 3 AND distraction_strikes>=0 AND (strike_tracking_available OR distraction_strikes=0) AND (status='COMPLETED' OR recall_total=0)",
            name="recall",
        ),
        CheckConstraint(
            "status<>'COMPLETED' OR (timing_integrity='MONOTONIC' AND actual_focus_seconds=planned_focus_seconds)",
            name="completion",
        ),
    )
