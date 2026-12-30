from datetime import datetime
from uuid import UUID

from sqlalchemy import CheckConstraint as Check
from sqlalchemy import ForeignKey, ForeignKeyConstraint, Index, UniqueConstraint, text
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Created, Synced


class StudyDocument(Created, Base):
    __tablename__ = "study_documents"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    original_filename: Mapped[str]
    mime_type: Mapped[str]
    file_size: Mapped[int]
    status: Mapped[str] = mapped_column(server_default="PROCESSING")
    failure_reason: Mapped[str | None]
    generated_question_count: Mapped[int] = mapped_column(server_default="0")
    constraints = (
        UniqueConstraint("user_id", "id"),
        Index("idx_study_pending", "created_at", postgresql_where=text("status='PROCESSING'")),
        Index("idx_documents_owner_created", "user_id", "created_at"),
        Check(
            "file_size BETWEEN 1 AND 10485760 AND mime_type IN ('application/pdf','image/png','image/jpeg','image/webp')",
            name="file",
        ),
        Check(
            "((status='PROCESSING' AND failure_reason IS NULL OR status='FAILED' AND nullif(trim(failure_reason),'') IS NOT NULL) AND generated_question_count=0) OR (status='READY' AND failure_reason IS NULL AND generated_question_count>0)",
            name="state",
        ),
    )


class Question(Synced, Created, Base):
    user_id: Mapped[UUID | None] = mapped_column(ForeignKey("user_profile.id", ondelete="CASCADE"))
    document_id: Mapped[UUID | None]
    __tablename__ = "question_bank"
    category: Mapped[str]
    difficulty: Mapped[int]
    question_text: Mapped[str]
    option_a: Mapped[str]
    option_b: Mapped[str]
    option_c: Mapped[str]
    option_d: Mapped[str]
    correct_option: Mapped[str]
    explanation: Mapped[str | None]
    source_type: Mapped[str] = mapped_column(server_default="BUILTIN")
    times_shown: Mapped[int] = mapped_column(server_default="0")
    last_shown_at: Mapped[datetime | None]
    constraints = (
        Check(
            "category IN ('GK','APTITUDE','REASONING','STUDY_NOTES') AND source_type IN ('BUILTIN','AI_STUDY_NOTE') AND (category='STUDY_NOTES')=(source_type='AI_STUDY_NOTE')",
            name="source",
        ),
        Check(
            "difficulty BETWEEN 1 AND 3 AND correct_option IN ('A','B','C','D') AND times_shown>=0",
            name="grade",
        ),
        Check(
            "(source_type='BUILTIN' AND user_id IS NULL AND document_id IS NULL) OR (source_type='AI_STUDY_NOTE' AND user_id IS NOT NULL AND document_id IS NOT NULL)",
            name="ownership",
        ),
        ForeignKeyConstraint(
            ["user_id", "document_id"],
            ["study_documents.user_id", "study_documents.id"],
            ondelete="CASCADE",
        ),
        Index("idx_question_sync", "user_id", "server_updated_at"),
        Index("idx_question_doc", "document_id"),
        Index("idx_question_selection", "category", "difficulty", "times_shown", "last_shown_at"),
    )
