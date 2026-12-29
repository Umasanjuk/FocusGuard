"""authentication

Revision ID: 0002
Revises: 0001
Create Date: 2026-12-28 17:32:58.314219

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0002"
down_revision: str | Sequence[str] | None = "0001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Upgrade schema."""
    op.create_table(
        "refresh_tokens",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("family_id", sa.Uuid(), nullable=False),
        sa.Column("token_hash", sa.LargeBinary(), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("revoked_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
        sa.CheckConstraint("expires_at>created_at", name=op.f("ck_refresh_tokens_expiry")),
        sa.CheckConstraint(
            "octet_length(token_hash)=32", name=op.f("ck_refresh_tokens_hash_length")
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["user_profile.id"],
            name=op.f("fk_refresh_tokens_user_id"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_refresh_tokens")),
        sa.UniqueConstraint("token_hash", name=op.f("uq_refresh_tokens_token_hash")),
    )
    op.create_index(
        "ix_refresh_family_owner", "refresh_tokens", ["user_id", "family_id"], unique=False
    )
    op.create_index(
        "uq_refresh_active_family",
        "refresh_tokens",
        ["family_id"],
        unique=True,
        postgresql_where=sa.text("revoked_at IS NULL"),
    )
    op.add_column("user_profile", sa.Column("email_digest", sa.LargeBinary(), nullable=True))
    op.add_column("user_profile", sa.Column("password_hash", sa.String(), nullable=True))
    op.create_unique_constraint(
        op.f("uq_user_profile_email_digest"), "user_profile", ["email_digest"]
    )

    op.create_check_constraint(
        op.f("ck_user_profile_credentials"),
        "user_profile",
        "(email_digest IS NULL AND password_hash IS NULL) OR (email_digest IS NOT NULL AND octet_length(email_digest)=32 AND password_hash IS NOT NULL AND is_onboarding_complete)",
    )


def downgrade() -> None:
    """Downgrade schema."""
    op.drop_constraint(op.f("ck_user_profile_credentials"), "user_profile", type_="check")
    op.drop_constraint(op.f("uq_user_profile_email_digest"), "user_profile", type_="unique")
    op.drop_column("user_profile", "password_hash")
    op.drop_column("user_profile", "email_digest")
    op.drop_index(
        "uq_refresh_active_family",
        table_name="refresh_tokens",
        postgresql_where=sa.text("revoked_at IS NULL"),
    )
    op.drop_index("ix_refresh_family_owner", table_name="refresh_tokens")
    op.drop_table("refresh_tokens")
