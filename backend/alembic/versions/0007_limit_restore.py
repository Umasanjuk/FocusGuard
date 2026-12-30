"""Allow a transaction-scoped restore of exactly one app limit revision."""

from alembic import op

revision = "0007"
down_revision = "0006"


def upgrade():
    op.execute("""
    CREATE FUNCTION stamp_limit() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        IF TG_OP='UPDATE' AND OLD.deleted_at IS NOT NULL THEN
            IF NEW.deleted_at IS NOT NULL OR NEW.id <> OLD.id OR NEW.user_id <> OLD.user_id
               OR NEW.package_name <> OLD.package_name
               OR current_setting('focusguard.restore_limit', true) IS DISTINCT FROM
                  concat(OLD.id, '/', extract(epoch FROM OLD.server_updated_at)) THEN
                RAISE EXCEPTION 'Invalid limit restoration' USING ERRCODE='23514';
            END IF;
            PERFORM set_config('focusguard.restore_limit', '', true);
        END IF;
        UPDATE user_profile SET sync_cursor=greatest(clock_timestamp(),sync_cursor
            + interval '1 microsecond') WHERE id=NEW.user_id
            RETURNING sync_cursor INTO NEW.server_updated_at;
        IF NEW.deleted_at IS NOT NULL THEN NEW.deleted_at:=NEW.server_updated_at; END IF;
        RETURN NEW;
    END $$""")
    replace_trigger("stamp_limit")


def replace_trigger(function):
    op.execute("DROP TRIGGER trg_sync_stamp ON app_limits")
    op.execute(
        f"CREATE TRIGGER trg_sync_stamp BEFORE INSERT OR UPDATE ON app_limits "
        f"FOR EACH ROW EXECUTE FUNCTION {function}()"
    )


def downgrade():
    replace_trigger("stamp_sync")
    op.execute("DROP FUNCTION stamp_limit()")
