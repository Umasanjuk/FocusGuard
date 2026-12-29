"""study_notes

Revision ID: 0004
Revises: 0003
Create Date: 2026-12-28 18:42:27.524501

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0004"
down_revision: str | Sequence[str] | None = "0003"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Upgrade schema."""
    op.create_table(
        "study_documents",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("original_filename", sa.String(), nullable=False),
        sa.Column("mime_type", sa.String(), nullable=False),
        sa.Column("file_size", sa.Integer(), nullable=False),
        sa.Column("status", sa.String(), server_default="PROCESSING", nullable=False),
        sa.Column("failure_reason", sa.String(), nullable=True),
        sa.Column("generated_question_count", sa.Integer(), server_default="0", nullable=False),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("sync_status", sa.String(), server_default="SYNCED", nullable=False),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("clock_timestamp()"),
            nullable=False,
        ),
        sa.CheckConstraint(
            "((status='PROCESSING' AND failure_reason IS NULL OR status='FAILED' AND nullif(trim(failure_reason),'') IS NOT NULL) AND generated_question_count=0) OR (status='READY' AND failure_reason IS NULL AND generated_question_count>0)",
            name=op.f("ck_study_documents_state"),
        ),
        sa.CheckConstraint(
            "file_size BETWEEN 1 AND 10485760 AND mime_type IN ('application/pdf','image/png','image/jpeg','image/webp')",
            name=op.f("ck_study_documents_file"),
        ),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name=op.f("ck_study_documents_uuid4"),
        ),
        sa.CheckConstraint(
            "sync_status IN ('PENDING','SYNCED')", name=op.f("ck_study_documents_status")
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["user_profile.id"],
            name=op.f("fk_study_documents_user_id"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_study_documents")),
        sa.UniqueConstraint("user_id", "id", name=op.f("uq_study_documents_user_id_id")),
    )
    op.create_index(
        "idx_documents_owner_created", "study_documents", ["user_id", "created_at"], unique=False
    )
    op.add_column("question_bank", sa.Column("user_id", sa.Uuid(), nullable=True))
    op.add_column("question_bank", sa.Column("document_id", sa.Uuid(), nullable=True))
    op.add_column(
        "question_bank",
        sa.Column(
            "server_updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )
    op.create_index("idx_question_doc", "question_bank", ["document_id"], unique=False)
    op.create_index(
        "idx_question_sync", "question_bank", ["user_id", "server_updated_at"], unique=False
    )
    op.create_foreign_key(
        op.f("fk_question_bank_user_id_document_id"),
        "question_bank",
        "study_documents",
        ["user_id", "document_id"],
        ["user_id", "id"],
        ondelete="CASCADE",
    )
    op.create_foreign_key(
        op.f("fk_question_bank_user_id"),
        "question_bank",
        "user_profile",
        ["user_id"],
        ["id"],
        ondelete="CASCADE",
    )
    op.create_check_constraint(
        op.f("ck_question_bank_ownership"),
        "question_bank",
        "(source_type='BUILTIN' AND user_id IS NULL AND document_id IS NULL) OR (source_type='AI_STUDY_NOTE' AND user_id IS NOT NULL AND document_id IS NOT NULL)",
    )
    op.execute(
        "CREATE TRIGGER trg_stamp_change BEFORE INSERT OR UPDATE ON study_documents FOR EACH ROW EXECUTE FUNCTION stamp_change()"
    )
    op.execute(
        "CREATE TRIGGER trg_sync_stamp BEFORE INSERT OR UPDATE ON question_bank FOR EACH ROW WHEN (NEW.user_id IS NOT NULL) EXECUTE FUNCTION stamp_sync()"
    )


def downgrade() -> None:
    """Downgrade schema."""
    # Never strip private ownership or silently destroy uploaded study data.
    op.execute("LOCK TABLE study_documents, question_bank IN ACCESS EXCLUSIVE MODE")
    op.execute("""DO $$ BEGIN IF EXISTS (SELECT FROM study_documents) THEN
        RAISE EXCEPTION 'Archive and remove study documents before downgrading';
        END IF; END $$""")
    op.execute("DROP TRIGGER trg_sync_stamp ON question_bank")
    op.drop_constraint(op.f("ck_question_bank_ownership"), "question_bank", type_="check")
    op.drop_constraint(op.f("fk_question_bank_user_id"), "question_bank", type_="foreignkey")
    op.drop_constraint(
        op.f("fk_question_bank_user_id_document_id"), "question_bank", type_="foreignkey"
    )
    op.drop_index("idx_question_sync", table_name="question_bank")
    op.drop_index("idx_question_doc", table_name="question_bank")
    op.drop_column("question_bank", "server_updated_at")
    op.drop_column("question_bank", "document_id")
    op.drop_column("question_bank", "user_id")
    op.drop_index("idx_documents_owner_created", table_name="study_documents")
    op.drop_table("study_documents")
