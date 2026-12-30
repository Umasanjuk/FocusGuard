"""Immutable authenticated focus history. No device runtime or rewards."""

import sqlalchemy as sa

from alembic import op

revision = "0006"
down_revision = "0005"


def identities(study):
    names = "'app_limits','focus_schedules','schedule_apps','daily_usage_logs','unlock_attempts'"
    if study:
        names += ",'study_sessions'"
    op.drop_constraint(op.f("ck_sync_identities_entity"), "sync_identities", type_="check")
    op.create_check_constraint(
        op.f("ck_sync_identities_entity"), "sync_identities", f"entity IN ({names})"
    )


def upgrade():
    identities(True)
    op.create_table(
        "study_sessions",
        sa.Column("id", sa.UUID(), primary_key=True),
        sa.Column(
            "user_id",
            sa.UUID(),
            sa.ForeignKey("user_profile.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "server_updated_at",
            sa.DateTime(timezone=True),
            nullable=False,
            server_default=sa.func.now(),
        ),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            nullable=False,
            server_default=sa.func.clock_timestamp(),
        ),
        sa.Column("sync_status", sa.String(), nullable=False, server_default="SYNCED"),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name="uuid4",
        ),
        sa.CheckConstraint("sync_status IN ('PENDING','SYNCED')", name="status"),
        sa.Column("status", sa.String(), nullable=False),
        sa.Column("subject_tag", sa.String(), nullable=False),
        sa.Column("mode_id", sa.String(), nullable=False),
        sa.Column("preset", sa.String(), nullable=False),
        sa.Column("timing_integrity", sa.String(), nullable=False),
        sa.Column("focus_minutes", sa.Integer(), nullable=False),
        sa.Column("cycles", sa.Integer(), nullable=False),
        sa.Column("break_minutes", sa.Integer(), nullable=False),
        sa.Column("planned_focus_seconds", sa.Integer(), nullable=False),
        sa.Column("actual_focus_seconds", sa.Integer(), nullable=False),
        sa.Column("distraction_strikes", sa.Integer(), nullable=False),
        sa.Column("recall_total", sa.Integer(), nullable=False),
        sa.Column("recall_correct", sa.Integer(), nullable=False),
        sa.Column("strike_tracking_available", sa.Boolean(), nullable=False),
        sa.Column("started_at_utc_ms", sa.BigInteger(), nullable=False),
        sa.Column("ended_at_utc_ms", sa.BigInteger(), nullable=False),
        sa.CheckConstraint(
            "status IN ('COMPLETED','ABANDONED') AND timing_integrity IN ('MONOTONIC','UNVERIFIED')",
            name="terminal",
        ),
        sa.CheckConstraint(
            "focus_minutes BETWEEN 5 AND 180 AND cycles BETWEEN 1 AND 8 AND break_minutes BETWEEN 0 AND 60 AND planned_focus_seconds=focus_minutes*60*cycles AND actual_focus_seconds BETWEEN 0 AND planned_focus_seconds AND started_at_utc_ms>=0 AND ended_at_utc_ms>=started_at_utc_ms AND ended_at_utc_ms-started_at_utc_ms+5000>=actual_focus_seconds::bigint*1000",
            name="duration",
        ),
        sa.CheckConstraint(
            "recall_correct BETWEEN 0 AND recall_total AND recall_total BETWEEN 0 AND 3 AND distraction_strikes>=0 AND (strike_tracking_available OR distraction_strikes=0) AND (status='COMPLETED' OR recall_total=0)",
            name="recall",
        ),
        sa.CheckConstraint(
            "status<>'COMPLETED' OR (timing_integrity='MONOTONIC' AND actual_focus_seconds=planned_focus_seconds)",
            name="completion",
        ),
    )
    op.create_index("ix_study_sessions_cursor", "study_sessions", ["user_id", "server_updated_at"])
    op.execute(
        "CREATE TRIGGER trg_sync_stamp BEFORE INSERT ON study_sessions FOR EACH ROW EXECUTE FUNCTION stamp_sync()"
    )
    op.execute(
        "CREATE TRIGGER trg_sync_identity AFTER INSERT ON study_sessions FOR EACH ROW EXECUTE FUNCTION register_identity()"
    )
    op.execute("""CREATE FUNCTION guard_study_history() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        IF TG_OP='DELETE' AND NOT EXISTS(SELECT 1 FROM user_profile WHERE id=OLD.user_id) THEN
            RETURN OLD;
        END IF;
        RAISE EXCEPTION 'Immutable study history' USING ERRCODE='23514';
    END $$""")
    op.execute(
        "CREATE TRIGGER trg_study_guard BEFORE UPDATE OR DELETE ON study_sessions FOR EACH ROW EXECUTE FUNCTION guard_study_history()"
    )


def downgrade():
    op.drop_table("study_sessions")
    op.execute("DROP FUNCTION guard_study_history()")
    op.execute("DELETE FROM sync_identities WHERE entity='study_sessions'")
    identities(False)
