"""sync

Revision ID: 0003
Revises: 0002
Create Date: 2026-12-28 17:40:15.457141

"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0003"
down_revision: str | Sequence[str] | None = "0002"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


SYNC_TABLES = (
    "app_limits",
    "focus_schedules",
    "schedule_apps",
    "daily_usage_logs",
    "unlock_attempts",
)
COOLDOWN = "ck_daily_usage_logs_cooldown"


def upgrade() -> None:
    """Upgrade schema."""
    op.create_table(
        "sync_identities",
        sa.Column("client_id", sa.Uuid(), nullable=False),
        sa.Column("canonical_id", sa.Uuid(), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("entity", sa.String(), nullable=False),
        sa.CheckConstraint(
            "entity IN ('app_limits','focus_schedules','schedule_apps','daily_usage_logs','unlock_attempts')",
            name=op.f("ck_sync_identities_entity"),
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["user_profile.id"],
            name=op.f("fk_sync_identities_user_id"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("client_id", name=op.f("pk_sync_identities")),
    )
    op.create_index(
        "ix_sync_identity_owner", "sync_identities", ["user_id", "canonical_id"], unique=False
    )
    op.add_column("app_limits", sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True))
    op.add_column(
        "app_limits",
        sa.Column(
            "server_updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )
    op.create_index(
        "ix_app_limits_cursor", "app_limits", ["user_id", "server_updated_at"], unique=False
    )
    op.add_column(
        "daily_usage_logs",
        sa.Column(
            "server_updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )
    op.create_index(
        "ix_daily_usage_logs_cursor",
        "daily_usage_logs",
        ["user_id", "server_updated_at"],
        unique=False,
    )
    op.add_column(
        "focus_schedules", sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True)
    )
    op.add_column(
        "focus_schedules",
        sa.Column(
            "server_updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )
    op.create_index(
        "ix_focus_schedules_cursor",
        "focus_schedules",
        ["user_id", "server_updated_at"],
        unique=False,
    )
    op.add_column(
        "schedule_apps", sa.Column("deleted_at", sa.DateTime(timezone=True), nullable=True)
    )
    op.add_column(
        "schedule_apps",
        sa.Column(
            "server_updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )
    op.create_index(
        "ix_schedule_apps_cursor",
        "schedule_apps",
        ["schedule_id", "server_updated_at"],
        unique=False,
    )
    op.add_column(
        "unlock_attempts",
        sa.Column(
            "server_updated_at",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )
    op.create_index(
        "ix_unlock_attempts_cursor",
        "unlock_attempts",
        ["user_id", "server_updated_at"],
        unique=False,
    )
    op.add_column(
        "user_profile",
        sa.Column(
            "sync_cursor",
            sa.DateTime(timezone=True),
            server_default=sa.text("now()"),
            nullable=False,
        ),
    )

    op.drop_constraint(op.f(COOLDOWN), "daily_usage_logs", type_="check")
    op.execute(
        "UPDATE daily_usage_logs SET cooldown_boot=NULL, cooldown_elapsed_ms=NULL WHERE cooldown_boot IS NOT NULL"
    )
    op.create_check_constraint(
        op.f(COOLDOWN), "daily_usage_logs", "cooldown_boot IS NULL AND cooldown_elapsed_ms IS NULL"
    )

    # Serialize stamps with the same owner row used by pull. Transaction timestamps
    # alone can miss a write when concurrent transactions commit out of order.
    op.execute("""
    CREATE FUNCTION stamp_sync() RETURNS trigger LANGUAGE plpgsql AS $$
    DECLARE owner_id uuid;
    BEGIN
        IF TG_TABLE_NAME='schedule_apps' THEN
            SELECT user_id INTO STRICT owner_id FROM focus_schedules WHERE id=NEW.schedule_id;
        ELSE
            owner_id:=NEW.user_id;
        END IF;
        UPDATE user_profile SET sync_cursor=greatest(clock_timestamp(),sync_cursor + interval '1 microsecond')
          WHERE id=owner_id RETURNING sync_cursor INTO NEW.server_updated_at;
        IF TG_TABLE_NAME IN ('app_limits','focus_schedules','schedule_apps') THEN
            IF TG_OP='UPDATE' AND OLD.deleted_at IS NOT NULL THEN
                RAISE EXCEPTION 'Tombstone is final' USING ERRCODE='23514';
            END IF;
            IF NEW.deleted_at IS NOT NULL THEN NEW.deleted_at:=NEW.server_updated_at; END IF;
        END IF;
        RETURN NEW;
    END $$""")
    op.execute("""
    CREATE FUNCTION register_identity() RETURNS trigger LANGUAGE plpgsql AS $$
    DECLARE owner_id uuid;
    BEGIN
        IF TG_TABLE_NAME='schedule_apps' THEN
            SELECT user_id INTO STRICT owner_id FROM focus_schedules WHERE id=NEW.schedule_id;
        ELSE
            owner_id:=NEW.user_id;
        END IF;
        INSERT INTO sync_identities(client_id,canonical_id,user_id,entity)
          VALUES (NEW.id,NEW.id,owner_id,TG_TABLE_NAME);
        RETURN NEW;
    END $$""")
    for table in SYNC_TABLES:
        source = (
            "schedule_apps t JOIN focus_schedules s ON s.id=t.schedule_id"
            if table == "schedule_apps"
            else f"{table} t"
        )
        op.execute(
            f"INSERT INTO sync_identities(client_id,canonical_id,user_id,entity) SELECT t.id,t.id,user_id,'{table}' FROM {source}"
        )
        op.execute(
            f"CREATE TRIGGER trg_sync_stamp BEFORE INSERT OR UPDATE ON {table} FOR EACH ROW EXECUTE FUNCTION stamp_sync()"
        )
        op.execute(
            f"CREATE TRIGGER trg_sync_identity AFTER INSERT ON {table} FOR EACH ROW EXECUTE FUNCTION register_identity()"
        )

    op.execute("""
    CREATE FUNCTION protect_usage() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        IF TG_OP='UPDATE' THEN
            IF NEW.package_name<>OLD.package_name OR NEW.usage_date<>OLD.usage_date
              OR (NEW.used_seconds,NEW.used_remainder_ms)<(OLD.used_seconds,OLD.used_remainder_ms)
              OR NEW.lives_remaining>OLD.lives_remaining
              OR (OLD.cooldown_until_utc IS NOT NULL AND (NEW.cooldown_until_utc IS NULL OR NEW.cooldown_until_utc<OLD.cooldown_until_utc))
              OR NEW.granted_extension_seconds<OLD.granted_extension_seconds OR NEW.extensions_count<OLD.extensions_count THEN
                RAISE EXCEPTION 'Usage rollback' USING ERRCODE='23514';
            END IF;
        END IF;
        IF (TG_OP='INSERT' AND (NEW.granted_extension_seconds<>0 OR NEW.extensions_count<>0))
            OR (TG_OP='UPDATE' AND (NEW.granted_extension_seconds,NEW.extensions_count)
                  IS DISTINCT FROM (OLD.granted_extension_seconds,OLD.extensions_count)) THEN
            IF NOT (SELECT NEW.extensions_count=count(*) AND
                    NEW.granted_extension_seconds=coalesce(sum(extension_granted_minutes),0)*60
                FROM unlock_attempts WHERE user_id=NEW.user_id AND package_name=NEW.package_name
                AND usage_date=NEW.usage_date AND is_correct) THEN
                RAISE EXCEPTION 'Unbacked extension' USING ERRCODE='23514';
            END IF;
        END IF;
        RETURN NEW;
    END $$""")
    op.execute(
        "CREATE TRIGGER trg_protect_usage BEFORE INSERT OR UPDATE ON daily_usage_logs FOR EACH ROW EXECUTE FUNCTION protect_usage()"
    )
    op.execute("""
    CREATE FUNCTION guard_ledger() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        IF TG_OP<>'INSERT' THEN
            RAISE EXCEPTION 'Attempts are append-only' USING ERRCODE='23514';
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM daily_usage_logs d
            JOIN app_limits a USING(user_id,package_name)
            JOIN user_profile p ON p.id=d.user_id
            JOIN question_bank q ON q.id=NEW.question_id
            WHERE d.user_id=NEW.user_id AND d.package_name=NEW.package_name AND d.usage_date=NEW.usage_date
              AND p.protection_mode='COGNITIVE_FRICTION' AND p.is_onboarding_complete
              AND a.deleted_at IS NULL AND a.is_active AND NOT d.is_hard_locked
              AND d.used_seconds::bigint>=a.daily_limit_minutes*60+d.granted_extension_seconds
              AND NEW.attempted_at<=clock_timestamp()
              AND extract(epoch FROM NEW.attempted_at)*1000=NEW.attempted_ms
              AND NOT EXISTS (
                  SELECT 1 FROM unlock_attempts prior WHERE prior.user_id=d.user_id
                    AND prior.package_name=d.package_name AND prior.usage_date=d.usage_date
                    AND prior.attempted_ms>=NEW.attempted_ms
              )
              AND (d.cooldown_until_utc IS NULL OR NEW.attempted_at>=d.cooldown_until_utc)
              AND q.source_type='BUILTIN' AND q.difficulty=least(3,d.extensions_count+1)
              AND NEW.is_correct=(NEW.selected_option=q.correct_option)
              AND NEW.extension_granted_minutes=CASE WHEN NEW.is_correct THEN a.extension_minutes ELSE 0 END
              AND NEW.lives_after_attempt=d.lives_remaining-CASE WHEN NEW.is_correct THEN 0 ELSE 1 END
            FOR UPDATE OF d
        ) THEN
            RAISE EXCEPTION 'Invalid grade or ineligible attempt' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
    END $$""")
    op.execute(
        "CREATE TRIGGER trg_ledger BEFORE INSERT OR UPDATE OR DELETE ON unlock_attempts FOR EACH ROW EXECUTE FUNCTION guard_ledger()"
    )
    op.execute("""
    CREATE FUNCTION apply_grade() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        UPDATE daily_usage_logs SET
            lives_remaining=NEW.lives_after_attempt,is_hard_locked=(NEW.lives_after_attempt=0),
            cooldown_until_utc=CASE WHEN NEW.is_correct THEN cooldown_until_utc
                ELSE greatest(cooldown_until_utc,NEW.attempted_at+interval '30 seconds') END,
            granted_extension_seconds=granted_extension_seconds+60*NEW.extension_granted_minutes,
            extensions_count=extensions_count+NEW.is_correct::int
          WHERE user_id=NEW.user_id AND package_name=NEW.package_name AND usage_date=NEW.usage_date;
        RETURN NEW;
    END $$""")
    op.execute(
        "CREATE TRIGGER trg_grade AFTER INSERT ON unlock_attempts FOR EACH ROW EXECUTE FUNCTION apply_grade()"
    )


def downgrade() -> None:
    """Downgrade schema."""
    for table in SYNC_TABLES:
        op.execute(f"DROP TRIGGER trg_sync_stamp ON {table}")
        op.execute(f"DROP TRIGGER trg_sync_identity ON {table}")
    op.execute("DROP TRIGGER trg_grade ON unlock_attempts")
    op.execute("DROP TRIGGER trg_ledger ON unlock_attempts")
    op.execute("DROP TRIGGER trg_protect_usage ON daily_usage_logs")
    for fn in ("apply_grade", "guard_ledger", "protect_usage", "register_identity", "stamp_sync"):
        op.execute(f"DROP FUNCTION {fn}()")
    op.drop_constraint(op.f(COOLDOWN), "daily_usage_logs", type_="check")
    # The old schema requires a boot tuple even for remote UTC-only deadlines.
    op.execute(
        "UPDATE daily_usage_logs SET cooldown_elapsed_ms=0,cooldown_boot=-1 WHERE cooldown_until_utc IS NOT NULL"
    )
    op.create_check_constraint(
        op.f(COOLDOWN),
        "daily_usage_logs",
        "num_nonnulls(cooldown_until_utc,cooldown_elapsed_ms,cooldown_boot) IN (0,3)",
    )
    op.drop_column("user_profile", "sync_cursor")
    op.drop_index("ix_unlock_attempts_cursor", table_name="unlock_attempts")
    op.drop_column("unlock_attempts", "server_updated_at")
    op.drop_index("ix_schedule_apps_cursor", table_name="schedule_apps")
    op.drop_column("schedule_apps", "server_updated_at")
    op.drop_column("schedule_apps", "deleted_at")
    op.drop_index("ix_focus_schedules_cursor", table_name="focus_schedules")
    op.drop_column("focus_schedules", "server_updated_at")
    op.drop_column("focus_schedules", "deleted_at")
    op.drop_index("ix_daily_usage_logs_cursor", table_name="daily_usage_logs")
    op.drop_column("daily_usage_logs", "server_updated_at")
    op.drop_index("ix_app_limits_cursor", table_name="app_limits")
    op.drop_column("app_limits", "server_updated_at")
    op.drop_column("app_limits", "deleted_at")
    op.drop_index("ix_sync_identity_owner", table_name="sync_identities")
    op.drop_table("sync_identities")
