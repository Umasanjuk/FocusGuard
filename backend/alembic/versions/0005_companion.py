"""Owner-graded study questions and optional companion domains."""

import sqlalchemy as sa

from alembic import op

revision = "0005"
down_revision = "0004"


def ledger(private: bool):
    predicate = "q.source_type='BUILTIN'"
    if private:
        predicate = (
            "(" + predicate + " OR (q.source_type='AI_STUDY_NOTE' AND q.user_id=NEW.user_id))"
        )
    op.execute(f"""CREATE OR REPLACE FUNCTION guard_ledger() RETURNS trigger LANGUAGE plpgsql AS $$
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
              AND {predicate} AND q.difficulty=least(3,d.extensions_count+1)
              AND NEW.is_correct=(NEW.selected_option=q.correct_option)
              AND NEW.extension_granted_minutes=CASE WHEN NEW.is_correct THEN a.extension_minutes ELSE 0 END
              AND NEW.lives_after_attempt=d.lives_remaining-CASE WHEN NEW.is_correct THEN 0 ELSE 1 END
            FOR UPDATE OF d
        ) THEN
            RAISE EXCEPTION 'Invalid grade or ineligible attempt' USING ERRCODE='23514';
        END IF;
        RETURN NEW;
    END $$""")


def upgrade():
    op.add_column(
        "app_limits",
        sa.Column("domains", sa.ARRAY(sa.String()), nullable=False, server_default="{}"),
    )
    ledger(True)


def downgrade():
    ledger(False)
    op.drop_column("app_limits", "domains")
