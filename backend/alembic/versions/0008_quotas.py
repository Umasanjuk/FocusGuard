"""Shared short-lived quota counters, never sync or store raw identities."""

import sqlalchemy as sa

from alembic import op

revision = "0008"
down_revision = "0007"


def upgrade():
    op.create_table(
        "quota_buckets",
        sa.Column("key", sa.LargeBinary(), primary_key=True),
        sa.Column("used", sa.Integer(), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_quota_buckets_expires_at", "quota_buckets", ["expires_at"])
    op.execute(
        "CREATE INDEX idx_study_pending ON study_documents(created_at) WHERE status='PROCESSING'"
    )


def downgrade():
    op.drop_index("idx_study_pending", table_name="study_documents")
    op.drop_table("quota_buckets")
