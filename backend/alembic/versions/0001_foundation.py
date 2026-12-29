"""foundation

Revision ID: 0001
Revises:
Create Date: 2026-12-28 17:22:03.631778

"""

import json
from collections.abc import Sequence
from pathlib import Path

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0001"
down_revision: str | Sequence[str] | None = None
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    """Upgrade schema."""
    questions = op.create_table(
        "question_bank",
        sa.Column("category", sa.String(), nullable=False),
        sa.Column("difficulty", sa.Integer(), nullable=False),
        sa.Column("question_text", sa.String(), nullable=False),
        sa.Column("option_a", sa.String(), nullable=False),
        sa.Column("option_b", sa.String(), nullable=False),
        sa.Column("option_c", sa.String(), nullable=False),
        sa.Column("option_d", sa.String(), nullable=False),
        sa.Column("correct_option", sa.String(), nullable=False),
        sa.Column("explanation", sa.String(), nullable=True),
        sa.Column("source_type", sa.String(), server_default="BUILTIN", nullable=False),
        sa.Column("times_shown", sa.Integer(), server_default="0", nullable=False),
        sa.Column("last_shown_at", sa.DateTime(timezone=True), nullable=True),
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
            "category IN ('GK','APTITUDE','REASONING','STUDY_NOTES') AND source_type IN ('BUILTIN','AI_STUDY_NOTE') AND (category='STUDY_NOTES')=(source_type='AI_STUDY_NOTE')",
            name=op.f("ck_question_bank_source"),
        ),
        sa.CheckConstraint(
            "difficulty BETWEEN 1 AND 3 AND correct_option IN ('A','B','C','D') AND times_shown>=0",
            name=op.f("ck_question_bank_grade"),
        ),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name=op.f("ck_question_bank_uuid4"),
        ),
        sa.CheckConstraint(
            "sync_status IN ('PENDING','SYNCED')", name=op.f("ck_question_bank_status")
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_question_bank")),
    )
    op.create_index(
        "idx_question_selection",
        "question_bank",
        ["category", "difficulty", "times_shown", "last_shown_at"],
        unique=False,
    )
    op.create_table(
        "user_profile",
        sa.Column("full_name", sa.LargeBinary(), nullable=False),
        sa.Column("email", sa.LargeBinary(), nullable=False),
        sa.Column("phone_number", sa.LargeBinary(), nullable=False),
        sa.Column("age", sa.Integer(), nullable=False),
        sa.Column("protection_mode", sa.String(), nullable=False),
        sa.Column("timezone", sa.String(), server_default="UTC", nullable=False),
        sa.Column("is_onboarding_complete", sa.Boolean(), server_default="false", nullable=False),
        sa.Column("remind", sa.Boolean(), server_default="false", nullable=False),
        sa.Column("bedtime_start", sa.Integer(), nullable=True),
        sa.Column("bedtime_end", sa.Integer(), nullable=True),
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
            "protection_mode=CASE WHEN age<30 THEN 'COGNITIVE_FRICTION' ELSE 'GENTLE_WELLNESS' END",
            name=op.f("ck_user_profile_mode"),
        ),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name=op.f("ck_user_profile_uuid4"),
        ),
        sa.CheckConstraint(
            "sync_status IN ('PENDING','SYNCED')", name=op.f("ck_user_profile_status")
        ),
        sa.CheckConstraint("age BETWEEN 5 AND 120", name=op.f("ck_user_profile_age")),
        sa.CheckConstraint(
            "num_nonnulls(bedtime_start,bedtime_end)=0 OR (num_nonnulls(bedtime_start,bedtime_end)=2 AND bedtime_start BETWEEN 0 AND 1439 AND bedtime_end BETWEEN 0 AND 1439 AND bedtime_start<>bedtime_end)",
            name=op.f("ck_user_profile_bedtime"),
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_user_profile")),
    )
    op.create_table(
        "app_limits",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("package_name", sa.String(), nullable=False),
        sa.Column("app_label", sa.String(), nullable=False),
        sa.Column("daily_limit_minutes", sa.Integer(), nullable=False),
        sa.Column("extension_minutes", sa.Integer(), server_default="5", nullable=False),
        sa.Column("max_daily_lives", sa.Integer(), server_default="3", nullable=False),
        sa.Column("cooldown_seconds", sa.Integer(), server_default="30", nullable=False),
        sa.Column("tracking_since_ms", sa.BigInteger(), server_default="0", nullable=False),
        sa.Column("observed_until_ms", sa.BigInteger(), server_default="0", nullable=False),
        sa.Column("next_date", sa.Date(), nullable=True),
        sa.Column("next_minutes", sa.Integer(), nullable=True),
        sa.Column("next_extension", sa.Integer(), nullable=True),
        sa.Column("next_active", sa.Boolean(), nullable=True),
        sa.Column("is_active", sa.Boolean(), server_default="true", nullable=False),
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
            "btrim(package_name)<>'' AND btrim(app_label)<>''", name=op.f("ck_app_limits_names")
        ),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name=op.f("ck_app_limits_uuid4"),
        ),
        sa.CheckConstraint(
            "sync_status IN ('PENDING','SYNCED')", name=op.f("ck_app_limits_status")
        ),
        sa.CheckConstraint(
            "daily_limit_minutes BETWEEN 1 AND 1440 AND extension_minutes IN (5,10) AND max_daily_lives=3 AND cooldown_seconds=30",
            name=op.f("ck_app_limits_policy"),
        ),
        sa.CheckConstraint(
            "num_nonnulls(next_date,next_minutes,next_extension,next_active) IN (0,4) AND (next_minutes IS NULL OR next_minutes BETWEEN 1 AND 1440) AND (next_extension IS NULL OR next_extension IN (5,10))",
            name=op.f("ck_app_limits_next"),
        ),
        sa.CheckConstraint(
            "tracking_since_ms>=0 AND observed_until_ms>=0", name=op.f("ck_app_limits_checkpoints")
        ),
        sa.ForeignKeyConstraint(
            ["user_id"], ["user_profile.id"], name=op.f("fk_app_limits_user_id"), ondelete="CASCADE"
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_app_limits")),
        sa.UniqueConstraint(
            "user_id", "package_name", name=op.f("uq_app_limits_user_id_package_name")
        ),
    )
    op.create_index(
        "idx_app_limits_active",
        "app_limits",
        ["user_id", "is_active", "package_name"],
        unique=False,
    )
    op.create_table(
        "focus_schedules",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("title", sa.String(), nullable=False),
        sa.Column("start_time_hhmm", sa.Time(), nullable=False),
        sa.Column("end_time_hhmm", sa.Time(), nullable=False),
        sa.Column("days_of_week", sa.String(), nullable=False),
        sa.Column("strict_lock", sa.Boolean(), server_default="true", nullable=False),
        sa.Column("is_enabled", sa.Boolean(), server_default="true", nullable=False),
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
            "days_of_week ~ '^[1-7](,[1-7])*$'", name=op.f("ck_focus_schedules_days")
        ),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name=op.f("ck_focus_schedules_uuid4"),
        ),
        sa.CheckConstraint(
            "sync_status IN ('PENDING','SYNCED')", name=op.f("ck_focus_schedules_status")
        ),
        sa.CheckConstraint(
            "start_time_hhmm<>end_time_hhmm AND extract(second FROM start_time_hhmm)=0 AND extract(second FROM end_time_hhmm)=0 AND extract(hour FROM start_time_hhmm)<24 AND extract(hour FROM end_time_hhmm)<24",
            name=op.f("ck_focus_schedules_times"),
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["user_profile.id"],
            name=op.f("fk_focus_schedules_user_id"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_focus_schedules")),
    )
    op.create_table(
        "daily_usage_logs",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("package_name", sa.String(), nullable=False),
        sa.Column("usage_date", sa.Date(), nullable=False),
        sa.Column("used_seconds", sa.Integer(), server_default="0", nullable=False),
        sa.Column("used_remainder_ms", sa.Integer(), server_default="0", nullable=False),
        sa.Column("overrun_ms", sa.BigInteger(), server_default="0", nullable=False),
        sa.Column("is_partial", sa.Boolean(), server_default="false", nullable=False),
        sa.Column("pending_question_id", sa.Uuid(), nullable=True),
        sa.Column("pending_attempt_id", sa.Uuid(), nullable=True),
        sa.Column("cooldown_elapsed_ms", sa.BigInteger(), nullable=True),
        sa.Column("cooldown_boot", sa.Integer(), nullable=True),
        sa.Column("cooldown_until_utc", sa.DateTime(timezone=True), nullable=True),
        sa.Column("granted_extension_seconds", sa.Integer(), server_default="0", nullable=False),
        sa.Column("extensions_count", sa.Integer(), server_default="0", nullable=False),
        sa.Column("lives_remaining", sa.Integer(), server_default="3", nullable=False),
        sa.Column("is_hard_locked", sa.Boolean(), server_default="false", nullable=False),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("sync_status", sa.String(), server_default="SYNCED", nullable=False),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("clock_timestamp()"),
            nullable=False,
        ),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name=op.f("ck_daily_usage_logs_uuid4"),
        ),
        sa.CheckConstraint(
            "sync_status IN ('PENDING','SYNCED')", name=op.f("ck_daily_usage_logs_status")
        ),
        sa.CheckConstraint(
            "(pending_question_id IS NULL)=(pending_attempt_id IS NULL)",
            name=op.f("ck_daily_usage_logs_offer"),
        ),
        sa.CheckConstraint(
            "lives_remaining BETWEEN 0 AND 3 AND is_hard_locked=(lives_remaining=0)",
            name=op.f("ck_daily_usage_logs_lock"),
        ),
        sa.CheckConstraint(
            "num_nonnulls(cooldown_until_utc,cooldown_elapsed_ms,cooldown_boot) IN (0,3)",
            name=op.f("ck_daily_usage_logs_cooldown"),
        ),
        sa.CheckConstraint(
            "used_seconds>=0 AND used_remainder_ms BETWEEN 0 AND 999 AND overrun_ms>=0 AND granted_extension_seconds>=0 AND extensions_count>=0",
            name=op.f("ck_daily_usage_logs_counters"),
        ),
        sa.ForeignKeyConstraint(
            ["pending_question_id"],
            ["question_bank.id"],
            name=op.f("fk_daily_usage_logs_pending_question_id"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["user_id", "package_name"],
            ["app_limits.user_id", "app_limits.package_name"],
            name=op.f("fk_daily_usage_logs_user_id_package_name"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["user_profile.id"],
            name=op.f("fk_daily_usage_logs_user_id"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_daily_usage_logs")),
        sa.UniqueConstraint(
            "pending_attempt_id", name=op.f("uq_daily_usage_logs_pending_attempt_id")
        ),
        sa.UniqueConstraint(
            "user_id",
            "package_name",
            "usage_date",
            name=op.f("uq_daily_usage_logs_user_id_package_name_usage_date"),
        ),
    )
    op.create_index(
        "idx_daily_usage_lookup",
        "daily_usage_logs",
        ["user_id", "usage_date", "package_name"],
        unique=False,
    )
    op.create_table(
        "schedule_apps",
        sa.Column("schedule_id", sa.Uuid(), nullable=False),
        sa.Column("limit_id", sa.Uuid(), nullable=False),
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("sync_status", sa.String(), server_default="SYNCED", nullable=False),
        sa.Column(
            "updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("clock_timestamp()"),
            nullable=False,
        ),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name=op.f("ck_schedule_apps_uuid4"),
        ),
        sa.CheckConstraint(
            "sync_status IN ('PENDING','SYNCED')", name=op.f("ck_schedule_apps_status")
        ),
        sa.ForeignKeyConstraint(
            ["limit_id"],
            ["app_limits.id"],
            name=op.f("fk_schedule_apps_limit_id"),
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["schedule_id"],
            ["focus_schedules.id"],
            name=op.f("fk_schedule_apps_schedule_id"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_schedule_apps")),
        sa.UniqueConstraint(
            "schedule_id", "limit_id", name=op.f("uq_schedule_apps_schedule_id_limit_id")
        ),
    )
    op.create_table(
        "unlock_attempts",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("package_name", sa.String(), nullable=False),
        sa.Column("usage_date", sa.Date(), nullable=False),
        sa.Column("question_id", sa.Uuid(), nullable=False),
        sa.Column("selected_option", sa.String(), nullable=False),
        sa.Column("is_correct", sa.Boolean(), nullable=False),
        sa.Column("extension_granted_minutes", sa.Integer(), server_default="0", nullable=False),
        sa.Column("lives_after_attempt", sa.Integer(), nullable=False),
        sa.Column("attempted_ms", sa.BigInteger(), nullable=False),
        sa.Column("elapsed_ms", sa.BigInteger(), nullable=False),
        sa.Column("boot_count", sa.Integer(), nullable=False),
        sa.Column(
            "attempted_at",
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
            "selected_option IN ('A','B','C','D') AND lives_after_attempt BETWEEN 0 AND 3 AND attempted_ms>=0 AND elapsed_ms>=0",
            name=op.f("ck_unlock_attempts_attempt"),
        ),
        sa.CheckConstraint(
            "substring(id::text,15,1)='4' AND substring(id::text,20,1) IN ('8','9','a','b')",
            name=op.f("ck_unlock_attempts_uuid4"),
        ),
        sa.CheckConstraint(
            "sync_status IN ('PENDING','SYNCED')", name=op.f("ck_unlock_attempts_status")
        ),
        sa.CheckConstraint(
            "(is_correct AND extension_granted_minutes IN (5,10)) OR (NOT is_correct AND extension_granted_minutes=0)",
            name=op.f("ck_unlock_attempts_award"),
        ),
        sa.ForeignKeyConstraint(
            ["question_id"],
            ["question_bank.id"],
            name=op.f("fk_unlock_attempts_question_id"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["user_id", "package_name", "usage_date"],
            [
                "daily_usage_logs.user_id",
                "daily_usage_logs.package_name",
                "daily_usage_logs.usage_date",
            ],
            name=op.f("fk_unlock_attempts_user_id_package_name_usage_date"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["user_profile.id"],
            name=op.f("fk_unlock_attempts_user_id"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_unlock_attempts")),
    )
    op.create_index(
        "idx_unlock_attempts_history",
        "unlock_attempts",
        ["user_id", "usage_date", "package_name"],
        unique=False,
    )

    bank = Path(__file__).resolve().parents[1] / "data" / "question_bank_v1.json"
    op.bulk_insert(questions, json.loads(bank.read_text(encoding="utf-8")))

    op.execute("""
    CREATE FUNCTION guard_profile() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        IF TG_OP='UPDATE' AND OLD.is_onboarding_complete AND
           (NOT NEW.is_onboarding_complete OR NEW.id<>OLD.id OR NEW.age<>OLD.age
            OR NEW.protection_mode<>OLD.protection_mode) THEN
            RAISE EXCEPTION 'Completed profile is immutable' USING ERRCODE='23514';
        END IF;
        IF TG_OP='INSERT' OR NEW.timezone IS DISTINCT FROM OLD.timezone THEN
            IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name=NEW.timezone) THEN
                RAISE EXCEPTION 'Unrecognized time zone' USING ERRCODE='23514';
            END IF;
        END IF;
        RETURN NEW;
    END $$""")
    op.execute("""CREATE TRIGGER trg_lock_user_age_and_mode BEFORE INSERT OR UPDATE
        ON user_profile FOR EACH ROW EXECUTE FUNCTION guard_profile()""")

    op.execute("""
    CREATE FUNCTION guard_schedule_owner() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM focus_schedules s JOIN app_limits a ON a.user_id=s.user_id
            WHERE s.id=NEW.schedule_id AND a.id=NEW.limit_id) THEN
            RAISE EXCEPTION 'Inconsistent schedule owner' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
    END $$""")
    op.execute("""CREATE TRIGGER trg_schedule_owner BEFORE INSERT OR UPDATE ON schedule_apps
        FOR EACH ROW EXECUTE FUNCTION guard_schedule_owner()""")

    op.execute("""
    CREATE FUNCTION stamp_change() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        IF TG_OP='UPDATE' THEN
            IF NEW.id<>OLD.id OR (to_jsonb(NEW)->'user_id') IS DISTINCT FROM (to_jsonb(OLD)->'user_id') THEN
                RAISE EXCEPTION 'Record identity cannot change' USING ERRCODE='23514';
            END IF;
            NEW.updated_at=greatest(clock_timestamp(),OLD.updated_at + interval '1 microsecond');
        ELSE
            NEW.updated_at=clock_timestamp();
        END IF;
        RETURN NEW;
    END $$""")
    for table in (
        "user_profile",
        "app_limits",
        "focus_schedules",
        "schedule_apps",
        "daily_usage_logs",
        "question_bank",
        "unlock_attempts",
    ):
        op.execute(
            f"CREATE TRIGGER trg_stamp_change BEFORE INSERT OR UPDATE ON {table} "
            "FOR EACH ROW EXECUTE FUNCTION stamp_change()"
        )


def downgrade() -> None:
    """Downgrade schema."""
    op.drop_index("idx_unlock_attempts_history", table_name="unlock_attempts")
    op.drop_table("unlock_attempts")
    op.drop_table("schedule_apps")
    op.drop_index("idx_daily_usage_lookup", table_name="daily_usage_logs")
    op.drop_table("daily_usage_logs")
    op.drop_table("focus_schedules")
    op.drop_index("idx_app_limits_active", table_name="app_limits")
    op.drop_table("app_limits")
    op.drop_table("user_profile")
    op.drop_index("idx_question_selection", table_name="question_bank")
    op.drop_table("question_bank")

    op.execute("DROP FUNCTION stamp_change()")
    op.execute("DROP FUNCTION guard_schedule_owner()")
    op.execute("DROP FUNCTION guard_profile()")
