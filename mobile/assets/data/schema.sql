PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;
PRAGMA recursive_triggers = ON;

CREATE TABLE user_profile (
    id                      TEXT NOT NULL PRIMARY KEY CHECK (
        length(id) = 36 AND id GLOB '????????-????-4???-[89ab]???-????????????'
        AND length(replace(id,'-','')) = 32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'),
    full_name               TEXT NOT NULL,
    email                   TEXT NOT NULL UNIQUE,
    phone_number            TEXT NOT NULL,
    age                     INTEGER NOT NULL CHECK (typeof(age) = 'integer' AND age BETWEEN 5 AND 120),
    protection_mode         TEXT NOT NULL CHECK (protection_mode IN ('COGNITIVE_FRICTION', 'GENTLE_WELLNESS')),
    remind                  INTEGER NOT NULL DEFAULT 0 CHECK (remind IN (0,1)),
    bedtime_start           INTEGER CHECK (bedtime_start BETWEEN 0 AND 1439),
    bedtime_end             INTEGER CHECK (bedtime_end BETWEEN 0 AND 1439),
    is_onboarding_complete  INTEGER NOT NULL DEFAULT 0 CHECK (is_onboarding_complete IN (0, 1)),
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED')),
    created_at              TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at              TEXT NOT NULL DEFAULT (datetime('now')),
    CHECK (protection_mode = CASE WHEN age < 30 THEN 'COGNITIVE_FRICTION' ELSE 'GENTLE_WELLNESS' END),
    CHECK ((bedtime_start IS NULL AND bedtime_end IS NULL) OR
           (bedtime_start IS NOT NULL AND bedtime_end IS NOT NULL AND bedtime_start <> bedtime_end))
);

CREATE TRIGGER trg_lock_user_age_and_mode
BEFORE UPDATE ON user_profile
WHEN OLD.is_onboarding_complete = 1
 AND (NEW.is_onboarding_complete <> 1 OR NEW.id <> OLD.id OR NEW.age <> OLD.age OR NEW.protection_mode != OLD.protection_mode)
BEGIN
    SELECT RAISE(ABORT, 'Age and protection_mode are immutable after onboarding.');
END;

CREATE TRIGGER trg_single_profile
BEFORE INSERT ON user_profile WHEN EXISTS (SELECT 1 FROM user_profile)
BEGIN
    SELECT RAISE(ABORT, 'A local profile already exists.');
END;

CREATE TRIGGER trg_protect_profile
BEFORE DELETE ON user_profile WHEN OLD.is_onboarding_complete = 1
BEGIN
    SELECT RAISE(ABORT, 'A completed profile cannot be deleted by a row operation.');
END;

CREATE TABLE app_limits (
    id                      TEXT NOT NULL PRIMARY KEY CHECK (
        length(id) = 36 AND id GLOB '????????-????-4???-[89ab]???-????????????'
        AND length(replace(id,'-','')) = 32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'),
    user_id                 TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE,
    package_name            TEXT NOT NULL,
    app_label               TEXT NOT NULL,
    daily_limit_minutes     INTEGER NOT NULL CHECK (typeof(daily_limit_minutes) = 'integer' AND daily_limit_minutes BETWEEN 1 AND 1440),
    extension_minutes       INTEGER NOT NULL DEFAULT 5 CHECK (extension_minutes IN (5, 10)),
    max_daily_lives         INTEGER NOT NULL DEFAULT 3 CHECK (max_daily_lives = 3),
    cooldown_seconds        INTEGER NOT NULL DEFAULT 30 CHECK (cooldown_seconds = 30),
    tracking_since_ms       INTEGER NOT NULL DEFAULT 0 CHECK (tracking_since_ms >= 0),
    observed_until_ms       INTEGER NOT NULL DEFAULT 0 CHECK (observed_until_ms >= 0),
    next_date               TEXT,
    next_minutes            INTEGER CHECK (next_minutes BETWEEN 1 AND 1440),
    next_extension          INTEGER CHECK (next_extension IN (5,10)),
    next_active             INTEGER CHECK (next_active IN (0,1)),
    is_active               INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED')),
    created_at              TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at              TEXT NOT NULL DEFAULT (datetime('now')),
    CHECK (length(trim(package_name)) > 0 AND length(trim(app_label)) > 0),
    CHECK ((next_date IS NULL AND next_minutes IS NULL AND next_extension IS NULL AND next_active IS NULL)
        OR (next_date IS NOT NULL AND next_minutes IS NOT NULL AND next_extension IS NOT NULL AND next_active IS NOT NULL)),
    UNIQUE (user_id, package_name)
);

CREATE TABLE focus_schedules (
    id                      TEXT NOT NULL PRIMARY KEY CHECK (
        length(id) = 36 AND id GLOB '????????-????-4???-[89ab]???-????????????'
        AND length(replace(id,'-','')) = 32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'),
    user_id                 TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE,
    title                   TEXT NOT NULL,
    start_time_hhmm         TEXT NOT NULL CHECK (start_time_hhmm GLOB '[0-2][0-9]:[0-5][0-9]' AND start_time_hhmm < '24:00'),
    end_time_hhmm           TEXT NOT NULL CHECK (end_time_hhmm GLOB '[0-2][0-9]:[0-5][0-9]' AND end_time_hhmm < '24:00' AND end_time_hhmm <> start_time_hhmm),
    days_of_week            TEXT NOT NULL CHECK (days_of_week <> '' AND days_of_week NOT GLOB '*[^1-7,]*'
        AND days_of_week NOT LIKE '%,,%' AND days_of_week NOT LIKE ',%' AND days_of_week NOT LIKE '%,'),
    strict_lock             INTEGER NOT NULL DEFAULT 1 CHECK (strict_lock IN (0, 1)),
    is_enabled              INTEGER NOT NULL DEFAULT 1 CHECK (is_enabled IN (0, 1)),
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED')),
    created_at              TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at              TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE schedule_apps (
    id                      TEXT NOT NULL PRIMARY KEY CHECK (
        length(id) = 36 AND id GLOB '????????-????-4???-[89ab]???-????????????'
        AND length(replace(id,'-','')) = 32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'),
    schedule_id             TEXT NOT NULL REFERENCES focus_schedules(id) ON DELETE CASCADE,
    limit_id                TEXT NOT NULL REFERENCES app_limits(id) ON DELETE CASCADE,
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING','SYNCED')),
    UNIQUE (schedule_id, limit_id)
);

CREATE TABLE daily_usage_logs (
    id                          TEXT NOT NULL PRIMARY KEY CHECK (
        length(id) = 36 AND id GLOB '????????-????-4???-[89ab]???-????????????'
        AND length(replace(id,'-','')) = 32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'),
    user_id                     TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE,
    package_name                TEXT NOT NULL,
    usage_date                  TEXT NOT NULL CHECK (length(usage_date) = 10 AND date(usage_date, '+0 days') IS usage_date),
    used_remainder_ms           INTEGER NOT NULL DEFAULT 0 CHECK (used_remainder_ms BETWEEN 0 AND 999),
    overrun_ms                  INTEGER NOT NULL DEFAULT 0 CHECK (overrun_ms >= 0),
    is_partial                  INTEGER NOT NULL DEFAULT 0 CHECK (is_partial IN (0,1)),
    pending_question_id         TEXT REFERENCES question_bank(id) ON DELETE RESTRICT,
    pending_attempt_id          TEXT UNIQUE,
    cooldown_elapsed_ms         INTEGER,
    cooldown_boot               INTEGER,
    used_seconds                INTEGER NOT NULL DEFAULT 0 CHECK (used_seconds >= 0),
    granted_extension_seconds   INTEGER NOT NULL DEFAULT 0 CHECK (granted_extension_seconds >= 0),
    extensions_count            INTEGER NOT NULL DEFAULT 0 CHECK (extensions_count >= 0),
    lives_remaining             INTEGER NOT NULL DEFAULT 3 CHECK (lives_remaining BETWEEN 0 AND 3),
    cooldown_until_utc          TEXT,
    is_hard_locked              INTEGER NOT NULL DEFAULT 0 CHECK (is_hard_locked IN (0, 1)),
    sync_status                 TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED')),
    updated_at                  TEXT NOT NULL DEFAULT (datetime('now')),
    CHECK (is_hard_locked = (lives_remaining = 0)),
    CHECK ((pending_question_id IS NULL) = (pending_attempt_id IS NULL)),
    CHECK ((cooldown_until_utc IS NULL) = (cooldown_elapsed_ms IS NULL)
       AND (cooldown_boot IS NULL) = (cooldown_elapsed_ms IS NULL)),
    FOREIGN KEY (user_id, package_name) REFERENCES app_limits(user_id, package_name) ON DELETE RESTRICT,
    UNIQUE (user_id, package_name, usage_date)
);

CREATE TABLE question_bank (
    id                      TEXT NOT NULL PRIMARY KEY CHECK (
        length(id) = 36 AND id GLOB '????????-????-4???-[89ab]???-????????????'
        AND length(replace(id,'-','')) = 32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'),
    category                TEXT NOT NULL CHECK (category IN ('GK', 'APTITUDE', 'REASONING', 'STUDY_NOTES')),
    difficulty              INTEGER NOT NULL CHECK (difficulty BETWEEN 1 AND 3),
    question_text           TEXT NOT NULL,
    option_a                TEXT NOT NULL,
    option_b                TEXT NOT NULL,
    option_c                TEXT NOT NULL,
    option_d                TEXT NOT NULL,
    correct_option          TEXT NOT NULL CHECK (correct_option IN ('A', 'B', 'C', 'D')),
    explanation             TEXT,
    source_type             TEXT NOT NULL DEFAULT 'BUILTIN' CHECK (source_type IN ('BUILTIN', 'AI_STUDY_NOTE')),
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING','SYNCED')),
    times_shown             INTEGER NOT NULL DEFAULT 0 CHECK (times_shown >= 0),
    last_shown_at           TEXT,
    created_at              TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE unlock_attempts (
    id                          TEXT NOT NULL PRIMARY KEY CHECK (
        length(id) = 36 AND id GLOB '????????-????-4???-[89ab]???-????????????'
        AND length(replace(id,'-','')) = 32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'),
    user_id                     TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE,
    package_name                TEXT NOT NULL,
    usage_date                  TEXT NOT NULL CHECK (length(usage_date) = 10 AND date(usage_date, '+0 days') IS usage_date),
    question_id                 TEXT NOT NULL REFERENCES question_bank(id) ON DELETE RESTRICT,
    selected_option             TEXT NOT NULL CHECK (selected_option IN ('A', 'B', 'C', 'D')),
    is_correct                  INTEGER NOT NULL CHECK (is_correct IN (0, 1)),
    extension_granted_minutes   INTEGER NOT NULL DEFAULT 0 CHECK (extension_granted_minutes IN (0,5,10)),
    lives_after_attempt         INTEGER NOT NULL CHECK (lives_after_attempt BETWEEN 0 AND 3),
    sync_status                 TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED')),
    attempted_ms                INTEGER NOT NULL CHECK (attempted_ms >= 0),
    elapsed_ms                  INTEGER NOT NULL CHECK (elapsed_ms >= 0),
    boot_count                  INTEGER NOT NULL,
    attempted_at                TEXT NOT NULL DEFAULT (datetime('now')),
    FOREIGN KEY (user_id, package_name, usage_date)
        REFERENCES daily_usage_logs(user_id, package_name, usage_date) ON DELETE RESTRICT
);

CREATE INDEX idx_app_limits_active ON app_limits (user_id, is_active, package_name);
CREATE INDEX idx_daily_usage_lookup ON daily_usage_logs (user_id, usage_date, package_name);
CREATE INDEX idx_question_selection ON question_bank (category, difficulty, times_shown, last_shown_at);
CREATE INDEX idx_unlock_attempts_history ON unlock_attempts (user_id, usage_date, package_name);

-- The service checks the current day, schedule and elapsed cooldown in the same
-- transaction. The database verifies the outstanding offer and every ledger value.
CREATE TRIGGER trg_verify_attempt
BEFORE INSERT ON unlock_attempts
WHEN NOT EXISTS (
    SELECT 1 FROM daily_usage_logs d
    JOIN app_limits a ON a.user_id=d.user_id AND a.package_name=d.package_name
    JOIN user_profile p ON p.id=d.user_id
    JOIN question_bank q ON q.id=d.pending_question_id
    WHERE d.user_id=NEW.user_id AND d.package_name=NEW.package_name AND d.usage_date=NEW.usage_date
      AND p.is_onboarding_complete=1 AND p.protection_mode='COGNITIVE_FRICTION'
      AND a.is_active=1 AND d.lives_remaining>0
      AND d.used_seconds*1000+d.used_remainder_ms >=
            (a.daily_limit_minutes*60+d.granted_extension_seconds)*1000+d.overrun_ms
      AND d.pending_attempt_id=NEW.id AND d.pending_question_id=NEW.question_id
      AND q.difficulty=min(3, d.extensions_count+1)
      AND NEW.is_correct=(NEW.selected_option=q.correct_option)
      AND NEW.extension_granted_minutes=NEW.is_correct*a.extension_minutes
      AND NEW.lives_after_attempt=d.lives_remaining-(1-NEW.is_correct)
      AND d.cooldown_until_utc IS NULL
)
BEGIN
    SELECT RAISE(ABORT, 'Stale offer or invalid grade.');
END;

CREATE TRIGGER trg_apply_attempt
AFTER INSERT ON unlock_attempts
BEGIN
    UPDATE daily_usage_logs
    SET pending_question_id=NULL, pending_attempt_id=NULL,
        lives_remaining=NEW.lives_after_attempt, is_hard_locked=(NEW.lives_after_attempt=0),
        cooldown_until_utc=CASE WHEN NEW.is_correct=0 THEN
            strftime('%Y-%m-%dT%H:%M:%fZ', (NEW.attempted_ms+30000)/1000.0, 'unixepoch') END,
        cooldown_elapsed_ms=CASE WHEN NEW.is_correct=0 THEN NEW.elapsed_ms+30000 END,
        cooldown_boot=CASE WHEN NEW.is_correct=0 THEN NEW.boot_count END,
        overrun_ms=CASE WHEN NEW.is_correct=1 THEN
            used_seconds*1000+used_remainder_ms - (granted_extension_seconds +
                (SELECT daily_limit_minutes*60 FROM app_limits
                 WHERE user_id=NEW.user_id AND package_name=NEW.package_name))*1000
            ELSE overrun_ms END,
        granted_extension_seconds=granted_extension_seconds+NEW.extension_granted_minutes*60,
        extensions_count=extensions_count+NEW.is_correct,
        updated_at=datetime('now'), sync_status='PENDING'
    WHERE user_id=NEW.user_id AND package_name=NEW.package_name AND usage_date=NEW.usage_date;
END;

CREATE TRIGGER trg_immutable_attempt
BEFORE UPDATE OF id,user_id,package_name,usage_date,question_id,selected_option,is_correct,
                 extension_granted_minutes,lives_after_attempt,attempted_at,attempted_ms,elapsed_ms,boot_count
ON unlock_attempts
BEGIN
    SELECT RAISE(ABORT, 'Submitted answers are immutable.');
END;

CREATE TRIGGER trg_keep_attempt
BEFORE DELETE ON unlock_attempts
BEGIN
    SELECT RAISE(ABORT, 'Submitted answers are immutable.');
END;

CREATE TRIGGER trg_no_revival
BEFORE UPDATE ON daily_usage_logs
WHEN NEW.lives_remaining > OLD.lives_remaining OR NEW.is_hard_locked < OLD.is_hard_locked
    OR NEW.user_id <> OLD.user_id OR NEW.package_name <> OLD.package_name OR NEW.usage_date <> OLD.usage_date
    OR NEW.granted_extension_seconds < OLD.granted_extension_seconds
    OR NEW.extensions_count < OLD.extensions_count
    OR NEW.used_seconds*1000+NEW.used_remainder_ms < OLD.used_seconds*1000+OLD.used_remainder_ms
BEGIN
    SELECT RAISE(ABORT, 'Daily counters cannot be rolled back.');
END;

-- Version 2
CREATE TABLE sync_metadata (
    singleton INTEGER PRIMARY KEY CHECK (singleton=1),
    device_id TEXT NOT NULL UNIQUE,
    timezone TEXT NOT NULL DEFAULT 'UTC',
    last_sync_cursor TEXT
);
ALTER TABLE app_limits ADD COLUMN domains TEXT NOT NULL DEFAULT '[]';
ALTER TABLE question_bank ADD COLUMN user_id TEXT REFERENCES user_profile(id);
ALTER TABLE question_bank ADD COLUMN document_id TEXT;
ALTER TABLE focus_schedules ADD COLUMN server_updated_at TEXT;
ALTER TABLE focus_schedules ADD COLUMN deleted_at TEXT;
ALTER TABLE app_limits ADD COLUMN server_updated_at TEXT;
ALTER TABLE app_limits ADD COLUMN deleted_at TEXT;
ALTER TABLE schedule_apps ADD COLUMN server_updated_at TEXT;
ALTER TABLE schedule_apps ADD COLUMN deleted_at TEXT;
ALTER TABLE daily_usage_logs ADD COLUMN server_updated_at TEXT;
ALTER TABLE question_bank ADD COLUMN server_updated_at TEXT;
ALTER TABLE unlock_attempts ADD COLUMN server_updated_at TEXT;

CREATE TRIGGER trg_question_owner_insert
BEFORE INSERT ON question_bank
WHEN NOT ((NEW.source_type='BUILTIN' AND NEW.user_id IS NULL AND NEW.document_id IS NULL AND NEW.category<>'STUDY_NOTES')
    OR (NEW.source_type='AI_STUDY_NOTE' AND NEW.category='STUDY_NOTES' AND NEW.user_id IS NOT NULL
        AND NEW.document_id IS NOT NULL AND NEW.server_updated_at IS NOT NULL))
BEGIN
    SELECT RAISE(ABORT, 'Invalid study owner');
END;

CREATE TRIGGER trg_question_owner_update
BEFORE UPDATE ON question_bank
WHEN NOT ((NEW.source_type='BUILTIN' AND NEW.user_id IS NULL AND NEW.document_id IS NULL AND NEW.category<>'STUDY_NOTES')
    OR (NEW.source_type='AI_STUDY_NOTE' AND NEW.category='STUDY_NOTES' AND NEW.user_id IS NOT NULL
        AND NEW.document_id IS NOT NULL AND NEW.server_updated_at IS NOT NULL))
BEGIN
    SELECT RAISE(ABORT, 'Invalid study owner');
END;
DROP TRIGGER trg_verify_attempt;
DROP TRIGGER trg_apply_attempt;
CREATE TRIGGER trg_verify_attempt
BEFORE INSERT ON unlock_attempts
WHEN NEW.server_updated_at IS NULL AND NOT EXISTS (
    SELECT 1 FROM daily_usage_logs d
    JOIN app_limits a ON a.user_id=d.user_id AND a.package_name=d.package_name
    JOIN user_profile p ON p.id=d.user_id
    JOIN question_bank q ON q.id=d.pending_question_id
    WHERE d.user_id=NEW.user_id AND d.package_name=NEW.package_name AND d.usage_date=NEW.usage_date
      AND p.is_onboarding_complete=1 AND p.protection_mode='COGNITIVE_FRICTION'
      AND a.deleted_at IS NULL AND (q.source_type='BUILTIN' OR q.user_id=d.user_id) AND a.is_active=1 AND d.lives_remaining>0
      AND d.used_seconds*1000+d.used_remainder_ms >=
            (a.daily_limit_minutes*60+d.granted_extension_seconds)*1000+d.overrun_ms
      AND d.pending_attempt_id=NEW.id AND d.pending_question_id=NEW.question_id
      AND q.difficulty=min(3, d.extensions_count+1)
      AND NEW.is_correct=(NEW.selected_option=q.correct_option)
      AND NEW.extension_granted_minutes=NEW.is_correct*a.extension_minutes
      AND NEW.lives_after_attempt=d.lives_remaining-(1-NEW.is_correct)
      AND d.cooldown_until_utc IS NULL
)
BEGIN
    SELECT RAISE(ABORT, 'Stale offer or invalid grade.');
END;

CREATE TRIGGER trg_apply_attempt
AFTER INSERT ON unlock_attempts
WHEN NEW.server_updated_at IS NULL
BEGIN
    UPDATE daily_usage_logs
    SET pending_question_id=NULL, pending_attempt_id=NULL,
        lives_remaining=NEW.lives_after_attempt, is_hard_locked=(NEW.lives_after_attempt=0),
        cooldown_until_utc=CASE WHEN NEW.is_correct=0 THEN
            strftime('%Y-%m-%dT%H:%M:%fZ', (NEW.attempted_ms+30000)/1000.0, 'unixepoch') END,
        cooldown_elapsed_ms=CASE WHEN NEW.is_correct=0 THEN NEW.elapsed_ms+30000 END,
        cooldown_boot=CASE WHEN NEW.is_correct=0 THEN NEW.boot_count END,
        overrun_ms=CASE WHEN NEW.is_correct=1 THEN
            used_seconds*1000+used_remainder_ms - (granted_extension_seconds +
                (SELECT daily_limit_minutes*60 FROM app_limits
                 WHERE user_id=NEW.user_id AND package_name=NEW.package_name))*1000
            ELSE overrun_ms END,
        granted_extension_seconds=granted_extension_seconds+NEW.extension_granted_minutes*60,
        extensions_count=extensions_count+NEW.is_correct,
        updated_at=datetime('now'), sync_status='PENDING'
    WHERE user_id=NEW.user_id AND package_name=NEW.package_name AND usage_date=NEW.usage_date;
END;


-- Version 3
-- Local-only journal. Half-open covered ranges include time hidden by the lock.
CREATE TABLE tracking_session_state (
    singleton INTEGER PRIMARY KEY CHECK(singleton=1),
    package_name TEXT,
    session_started_ms INTEGER,
    boot_count INTEGER,
    last_elapsed_ms INTEGER,
    last_wall_ms INTEGER,
    last_committed_ms INTEGER,
    last_heartbeat_ms INTEGER,
    last_reconciled_ms INTEGER,
    replay_from_ms INTEGER,
    screen_interactive INTEGER NOT NULL DEFAULT 0 CHECK(screen_interactive IN (0,1)),
    is_shielded INTEGER NOT NULL DEFAULT 0 CHECK(is_shielded IN (0,1)),
    last_error_ms INTEGER,
    last_error TEXT,
    interrupted INTEGER NOT NULL DEFAULT 0
);
INSERT INTO tracking_session_state(singleton) VALUES(1);
CREATE TABLE tracking_coverage (
    package_name TEXT NOT NULL,
    start_ms INTEGER NOT NULL,
    end_ms INTEGER NOT NULL CHECK(end_ms>start_ms),
    PRIMARY KEY(package_name,start_ms)
);
-- Preserve the legacy accounting boundary without importing old usage twice.
INSERT INTO tracking_coverage(package_name,start_ms,end_ms)
SELECT package_name,tracking_since_ms,observed_until_ms FROM app_limits
WHERE observed_until_ms>tracking_since_ms;
CREATE TABLE tracking_boundaries (
    wall_ms INTEGER PRIMARY KEY,
    -- 0 locks, 1 unlocks, 2 closes a foreground session without locking.
    boundary_kind INTEGER NOT NULL CHECK(boundary_kind IN (0,1,2))
);

-- Version 4
-- This database is device-local and has one immutable profile.
CREATE TABLE enforcement_preferences (
    package_name TEXT PRIMARY KEY NOT NULL,
    show_icon INTEGER NOT NULL DEFAULT 1 CHECK(show_icon IN (0,1))
);
CREATE TABLE enforcement_journal (
    package_name TEXT PRIMARY KEY NOT NULL,
    gate TEXT NOT NULL CHECK(gate IN ('OPEN','STUDY','CHALLENGE','WAIT','EXHAUSTED','CALM','PROTECTED')),
    updated_ms INTEGER NOT NULL
);
CREATE TABLE enforcement_diagnostics (
    id INTEGER PRIMARY KEY,
    package_name TEXT NOT NULL,
    gate TEXT NOT NULL,
    recorded_ms INTEGER NOT NULL
);
CREATE TRIGGER trg_enforcement_history
AFTER INSERT ON enforcement_diagnostics
BEGIN
    DELETE FROM enforcement_diagnostics WHERE id <= NEW.id - 128;
END;

-- Version 5
-- Removal intent is local. Only the resulting tombstones enter the existing sync feed.
-- Only the last optional urgent tag for each package is retained locally.
CREATE TABLE urgent_removal_tags (
    package_name TEXT PRIMARY KEY NOT NULL,
    removed_at TEXT NOT NULL,
    reason TEXT NOT NULL CHECK(reason IN ('Urgent','Work/Study','No longer needed'))
);
CREATE TABLE restriction_removals (
    package_name TEXT PRIMARY KEY NOT NULL,
    due_date TEXT NOT NULL,
    reason TEXT NOT NULL CHECK(reason IN ('Urgent','Work/Study','No longer needed','Unspecified'))
);
-- The current cloud contract treats a published tombstone as permanent.
-- Keep explicit re-adds local once the server has acknowledged removal.
CREATE TABLE local_reactivations (
    package_name TEXT PRIMARY KEY NOT NULL,
    server_deleted INTEGER NOT NULL CHECK(server_deleted IN (0,1))
);
CREATE TRIGGER trg_local_reactivation
AFTER UPDATE OF deleted_at ON app_limits
WHEN OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NULL AND NEW.sync_status='PENDING'
BEGIN
    INSERT OR REPLACE INTO local_reactivations(package_name,server_deleted)
      VALUES(NEW.package_name,OLD.sync_status='SYNCED');
END;

CREATE TRIGGER trg_limit_removed
AFTER UPDATE OF deleted_at ON app_limits
WHEN NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL
BEGIN
    UPDATE focus_schedules SET deleted_at=NEW.deleted_at,sync_status='PENDING'
      WHERE deleted_at IS NULL AND id IN (SELECT schedule_id FROM schedule_apps
        WHERE limit_id=NEW.id AND deleted_at IS NULL)
      AND NOT EXISTS (SELECT 1 FROM schedule_apps s WHERE s.schedule_id=focus_schedules.id
        AND s.limit_id<>NEW.id AND s.deleted_at IS NULL);
    UPDATE schedule_apps SET deleted_at=NEW.deleted_at,sync_status='PENDING'
      WHERE limit_id=NEW.id AND deleted_at IS NULL;
    DELETE FROM restriction_removals WHERE package_name=NEW.package_name;
    DELETE FROM local_reactivations WHERE package_name=NEW.package_name;
END;
CREATE TABLE study_sessions (
    id TEXT PRIMARY KEY NOT NULL,
    user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE,
    status TEXT NOT NULL CHECK(status IN ('RUNNING','WARNING','COMPLETED','ABANDONED')),
    subject_tag TEXT NOT NULL CHECK(length(trim(subject_tag)) BETWEEN 1 AND 64),
    preset TEXT NOT NULL,
    mode_id TEXT NOT NULL,
    seed INTEGER NOT NULL,
    focus_minutes INTEGER NOT NULL CHECK(focus_minutes BETWEEN 5 AND 180),
    cycles INTEGER NOT NULL CHECK(cycles BETWEEN 1 AND 8),
    break_minutes INTEGER NOT NULL CHECK(break_minutes BETWEEN 0 AND 60),
    recall_count INTEGER NOT NULL CHECK(recall_count BETWEEN 0 AND 3),
    started_at_utc_ms INTEGER NOT NULL,
    ended_at_utc_ms INTEGER,
    timing_integrity TEXT NOT NULL CHECK(timing_integrity IN ('MONOTONIC','UNVERIFIED')),
    CHECK((status IN ('COMPLETED','ABANDONED'))=(ended_at_utc_ms IS NOT NULL))
);
CREATE UNIQUE INDEX ux_running_study ON study_sessions(user_id) WHERE status IN ('RUNNING','WARNING');
CREATE TABLE study_session_runtime (
    session_id TEXT PRIMARY KEY NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
    boot_count INTEGER NOT NULL,
    last_elapsed_ms INTEGER NOT NULL,
    last_utc_ms INTEGER NOT NULL,
    elapsed_ms INTEGER NOT NULL CHECK(elapsed_ms>=0),
    committed_focus_ms INTEGER NOT NULL CHECK(committed_focus_ms BETWEEN 0 AND elapsed_ms),
    phase_end_utc_ms INTEGER NOT NULL,
    warning_until_utc_ms INTEGER,
    strikes INTEGER NOT NULL DEFAULT 0 CHECK(strikes>=0),
    revision INTEGER NOT NULL DEFAULT 0 CHECK(revision>=0)
);
CREATE TABLE study_session_apps (
    session_id TEXT NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
    slot INTEGER NOT NULL CHECK(slot BETWEEN 1 AND 5),
    app_ref TEXT NOT NULL CHECK(length(trim(app_ref))>0),
    PRIMARY KEY(session_id,slot), UNIQUE(session_id,app_ref)
);
CREATE TABLE study_recall_attempts (
    session_id TEXT NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
    slot INTEGER NOT NULL CHECK(slot BETWEEN 1 AND 3),
    question_id TEXT REFERENCES question_bank(id) ON DELETE SET NULL,
    source_type TEXT NOT NULL CHECK(source_type IN ('BUILTIN','AI_STUDY_NOTE')),
    selected_option TEXT CHECK(selected_option IN ('A','B','C','D')),
    is_correct INTEGER CHECK(is_correct IN (0,1)),
    CHECK((selected_option IS NULL)=(is_correct IS NULL)),
    PRIMARY KEY(session_id,slot), UNIQUE(session_id,question_id)
);
CREATE TABLE focus_xp_ledger (
    session_id TEXT NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
    reward_key TEXT NOT NULL CHECK(reward_key IN ('COMPLETION','RECALL_1','RECALL_2','RECALL_3')),
    points INTEGER NOT NULL CHECK(points>0),
    PRIMARY KEY(session_id,reward_key)
);
CREATE TRIGGER trg_verified_focus_reward
BEFORE INSERT ON focus_xp_ledger
WHEN NOT EXISTS (SELECT 1 FROM study_sessions WHERE id=NEW.session_id AND status='COMPLETED' AND timing_integrity='MONOTONIC')
BEGIN
    SELECT RAISE(ABORT, 'Unverified focus session');
END;

-- Version 6
-- v5 included timer-only installs, so zero historical strikes are unknown.
ALTER TABLE study_sessions ADD COLUMN sync_status TEXT NOT NULL DEFAULT 'LOCAL' CHECK(sync_status IN ('LOCAL','PENDING','SYNCED'));
ALTER TABLE study_sessions ADD COLUMN server_updated_at TEXT;
ALTER TABLE study_sessions ADD COLUMN strike_tracking_available INTEGER NOT NULL DEFAULT 0 CHECK(strike_tracking_available IN (0,1));
UPDATE study_sessions SET sync_status='PENDING',strike_tracking_available=EXISTS(
    SELECT 1 FROM study_session_runtime r WHERE r.session_id=study_sessions.id AND r.strikes>0)
    WHERE status IN ('COMPLETED','ABANDONED');
CREATE TRIGGER trg_study_terminal AFTER UPDATE OF status ON study_sessions
WHEN OLD.status IN ('RUNNING','WARNING') AND NEW.status IN ('COMPLETED','ABANDONED')
BEGIN
    UPDATE study_sessions SET sync_status='PENDING' WHERE id=NEW.id;
END;
CREATE TABLE focus_mode_unlocks (
    user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE,
    mode_id TEXT NOT NULL,
    PRIMARY KEY(user_id,mode_id)
);
CREATE VIEW earned_focus_modes AS
SELECT p.id AS user_id,m.mode_id FROM user_profile p CROSS JOIN (
    SELECT 'Sprout to Bonsai' AS mode_id,0 AS threshold
    UNION ALL SELECT 'Ice Melt' AS mode_id,0 AS threshold
    UNION ALL SELECT 'Campfire Blaze' AS mode_id,0 AS threshold
    UNION ALL SELECT 'Desert Hourglass' AS mode_id,0 AS threshold
    UNION ALL SELECT 'Lunar Eclipse' AS mode_id,0 AS threshold
    UNION ALL SELECT 'Beeswax Candle' AS mode_id,25 AS threshold
    UNION ALL SELECT 'Matcha / Tea Steep' AS mode_id,25 AS threshold
    UNION ALL SELECT 'Storm Lantern Charge' AS mode_id,25 AS threshold
    UNION ALL SELECT 'Cozy Cabin Build' AS mode_id,75 AS threshold
    UNION ALL SELECT 'Origami Crane' AS mode_id,75 AS threshold
    UNION ALL SELECT 'Paper Boat Voyage' AS mode_id,75 AS threshold
    UNION ALL SELECT 'Alchemist Potion' AS mode_id,150 AS threshold
    UNION ALL SELECT 'Snow Globe Calm' AS mode_id,150 AS threshold
    UNION ALL SELECT 'Blank Sketch to Canvas' AS mode_id,150 AS threshold
) m WHERE m.threshold<=COALESCE((SELECT sum(l.points) FROM focus_xp_ledger l
    JOIN study_sessions s ON s.id=l.session_id WHERE s.user_id=p.id
    AND s.status='COMPLETED' AND s.timing_integrity='MONOTONIC'),0);
INSERT INTO focus_mode_unlocks SELECT * FROM earned_focus_modes;
CREATE TRIGGER trg_starter_modes AFTER INSERT ON user_profile
BEGIN
    INSERT OR IGNORE INTO focus_mode_unlocks SELECT * FROM earned_focus_modes WHERE user_id=NEW.id;
END;
CREATE TRIGGER trg_unlock_modes AFTER INSERT ON focus_xp_ledger
BEGIN
    INSERT OR IGNORE INTO focus_mode_unlocks SELECT * FROM earned_focus_modes;
END;

-- Version 7
-- Local wellbeing history. No cloud identifiers or sync queue.
CREATE TABLE wellbeing_tracking_state (
 singleton INTEGER PRIMARY KEY CHECK(singleton=1),
 last_reconciled_ms INTEGER, replay_from_ms INTEGER, active_package TEXT, active_session_id TEXT,
 session_start_ms INTEGER, last_committed_ms INTEGER, last_elapsed_ms INTEGER, boot_count INTEGER,
 screen_interactive INTEGER NOT NULL DEFAULT 0 CHECK(screen_interactive IN (0,1)),
 shielded INTEGER NOT NULL DEFAULT 0 CHECK(shielded IN (0,1)),
 timezone TEXT NOT NULL, last_error_ms INTEGER, last_error_code TEXT
);
CREATE TABLE wellbeing_sessions (
 id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36 AND id GLOB '????????-????-4???-[89ab]???-????????????' AND length(replace(id,'-',''))=32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'), user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, session_id TEXT NOT NULL, package_name TEXT NOT NULL,
 usage_date TEXT NOT NULL CHECK(date(usage_date,'+0 days') IS usage_date), start_ms INTEGER NOT NULL, end_ms INTEGER NOT NULL,
 duration_ms INTEGER NOT NULL CHECK(duration_ms=end_ms-start_ms AND duration_ms>0),
 counts_as_open INTEGER NOT NULL DEFAULT 0 CHECK(counts_as_open IN (0,1)),
 kind TEXT NOT NULL CHECK(kind IN ('USAGE','SHIELD','BLOCKED')),
 source TEXT NOT NULL CHECK(source IN ('LIVE','RECOVERED','IMPORTED')),
 boot_count INTEGER, timezone TEXT NOT NULL,
 CHECK(kind='USAGE' OR counts_as_open=0),
 UNIQUE(user_id,session_id,start_ms)
);
CREATE UNIQUE INDEX ux_wellbeing_open_session ON wellbeing_sessions(user_id,session_id) WHERE counts_as_open=1;
CREATE UNIQUE INDEX idx_wb_session_range ON wellbeing_sessions(user_id,start_ms);
CREATE INDEX idx_wb_session_package ON wellbeing_sessions(user_id,package_name,start_ms);
-- Disjoint by induction. Only the predecessor and successor can intersect.
CREATE TRIGGER trg_wb_insert BEFORE INSERT ON wellbeing_sessions
WHEN (SELECT end_ms FROM wellbeing_sessions WHERE user_id=NEW.user_id AND start_ms<NEW.end_ms ORDER BY start_ms DESC LIMIT 1)>NEW.start_ms
BEGIN
 SELECT RAISE(ABORT,'Overlapping foreground interval');
END;
CREATE TRIGGER trg_wb_extend BEFORE UPDATE ON wellbeing_sessions
WHEN OLD.start_ms<>NEW.start_ms OR OLD.user_id<>NEW.user_id OR
 EXISTS(SELECT 1 FROM wellbeing_sessions WHERE user_id=NEW.user_id AND start_ms>OLD.start_ms AND start_ms<NEW.end_ms)
BEGIN
 SELECT RAISE(ABORT,'Invalid foreground extension');
END;
CREATE TABLE wellbeing_daily_apps (
 user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, usage_date TEXT NOT NULL CHECK(date(usage_date,'+0 days') IS usage_date), package_name TEXT NOT NULL, app_label TEXT NOT NULL CHECK(length(trim(app_label))>0),
 foreground_ms INTEGER NOT NULL DEFAULT 0 CHECK(foreground_ms>=0),
 goal_counted_ms INTEGER NOT NULL DEFAULT 0 CHECK(goal_counted_ms BETWEEN 0 AND foreground_ms),
 open_count INTEGER NOT NULL DEFAULT 0 CHECK(open_count>=0),
 session_count INTEGER NOT NULL DEFAULT 0 CHECK(session_count>=0),
 longest_session_ms INTEGER NOT NULL DEFAULT 0 CHECK(longest_session_ms BETWEEN 0 AND foreground_ms),
 PRIMARY KEY(user_id,usage_date,package_name)
);
CREATE INDEX idx_wb_daily_distribution ON wellbeing_daily_apps(user_id,usage_date,foreground_ms DESC);
CREATE TABLE wellbeing_hourly_apps (
 user_id TEXT NOT NULL, usage_date TEXT NOT NULL CHECK(date(usage_date,'+0 days') IS usage_date), package_name TEXT NOT NULL,
 hour INTEGER NOT NULL CHECK(hour BETWEEN 0 AND 23), foreground_ms INTEGER NOT NULL DEFAULT 0 CHECK(foreground_ms>=0),
 goal_counted_ms INTEGER NOT NULL DEFAULT 0 CHECK(goal_counted_ms BETWEEN 0 AND foreground_ms),
 open_count INTEGER NOT NULL DEFAULT 0 CHECK(open_count>=0),
 PRIMARY KEY(user_id,usage_date,package_name,hour),
 FOREIGN KEY(user_id,usage_date,package_name) REFERENCES wellbeing_daily_apps(user_id,usage_date,package_name) ON DELETE CASCADE
);
CREATE INDEX idx_wb_hourly_distribution ON wellbeing_hourly_apps(user_id,usage_date,hour);
CREATE TABLE wellbeing_goals (
 id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36 AND id GLOB '????????-????-4???-[89ab]???-????????????' AND length(replace(id,'-',''))=32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'), user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, effective_date TEXT NOT NULL CHECK(date(effective_date,'+0 days') IS effective_date),
 target_minutes INTEGER NOT NULL CHECK(target_minutes BETWEEN 1 AND 1440),
 reward_eligible INTEGER NOT NULL DEFAULT 0 CHECK(reward_eligible IN (0,1)),
 baseline_minutes INTEGER CHECK(baseline_minutes BETWEEN 0 AND 1500),
 accepted_at_ms INTEGER NOT NULL, origin TEXT NOT NULL CHECK(origin IN ('MANUAL','ADAPTIVE')),
 revision INTEGER NOT NULL CHECK(revision>0), UNIQUE(user_id,effective_date,revision), UNIQUE(user_id,id)
);
CREATE INDEX idx_wb_goal_effective ON wellbeing_goals(user_id,effective_date DESC,revision DESC);
CREATE TRIGGER trg_wb_goal_revision BEFORE UPDATE ON wellbeing_goals
BEGIN
 SELECT RAISE(ABORT,'Create a new goal revision');
END;
CREATE TABLE wellbeing_goal_exclusions (
 goal_id TEXT NOT NULL REFERENCES wellbeing_goals(id) ON DELETE CASCADE, package_name TEXT NOT NULL,
 scope TEXT NOT NULL CHECK(scope IN ('ESSENTIAL','STUDY_PHASE')), PRIMARY KEY(goal_id,package_name,scope)
);
CREATE TABLE wellbeing_days (
 user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, usage_date TEXT NOT NULL CHECK(date(usage_date,'+0 days') IS usage_date), timezone TEXT NOT NULL, day_start_ms INTEGER NOT NULL, day_end_ms INTEGER NOT NULL,
 total_ms INTEGER NOT NULL DEFAULT 0 CHECK(total_ms BETWEEN 0 AND day_end_ms-day_start_ms),
 goal_counted_ms INTEGER NOT NULL DEFAULT 0 CHECK(goal_counted_ms BETWEEN 0 AND total_ms),
 covered_ms INTEGER NOT NULL DEFAULT 0 CHECK(covered_ms BETWEEN 0 AND day_end_ms-day_start_ms),
 coverage TEXT NOT NULL CHECK(coverage IN ('OPEN','COMPLETE','PARTIAL','UNKNOWN','INVALID')),
 gap_flags INTEGER NOT NULL DEFAULT 0, goal_id TEXT, checked_at_ms INTEGER, qualified_focus_ms INTEGER,
 consistency_result INTEGER CHECK(consistency_result IN (0,1)),
 discipline_result INTEGER CHECK(discipline_result IN (0,1)), finalized_at_ms INTEGER,
 PRIMARY KEY(user_id,usage_date), CHECK(day_end_ms>day_start_ms),
 FOREIGN KEY(user_id,goal_id) REFERENCES wellbeing_goals(user_id,id),
 CHECK(discipline_result IS NOT 1 OR (coverage='COMPLETE' AND goal_id IS NOT NULL AND finalized_at_ms IS NOT NULL))
);
CREATE TABLE wellbeing_gaps (
 id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36 AND id GLOB '????????-????-4???-[89ab]???-????????????' AND length(replace(id,'-',''))=32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'), user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, start_ms INTEGER NOT NULL, end_ms INTEGER CHECK(end_ms>start_ms),
 reason TEXT NOT NULL CHECK(reason IN ('USAGE_REVOKED','SERVICE_GAP','EVENTS_MISSING','CLOCK_CHANGE','BOOT','OVERLAY_UNKNOWN','CLASSIFICATION_UNKNOWN','COLLECTOR_FAILURE'))
);
CREATE INDEX idx_wb_gaps ON wellbeing_gaps(user_id,start_ms,end_ms);
CREATE TABLE wellbeing_suggestions (
 id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36 AND id GLOB '????????-????-4???-[89ab]???-????????????' AND length(replace(id,'-',''))=32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'), user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, created_at_ms INTEGER NOT NULL, baseline_minutes INTEGER NOT NULL CHECK(baseline_minutes>=0),
 suggested_minutes INTEGER NOT NULL CHECK(suggested_minutes BETWEEN 1 AND 1440),
 status TEXT NOT NULL CHECK(status IN ('PENDING','ACCEPTED','MODIFIED','REJECTED','EXPIRED')), resolved_at_ms INTEGER
);
CREATE UNIQUE INDEX ux_wb_pending_suggestion ON wellbeing_suggestions(user_id) WHERE status='PENDING';
CREATE TABLE wellbeing_preferences (
 user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE PRIMARY KEY, enabled INTEGER NOT NULL DEFAULT 1 CHECK(enabled IN (0,1)),
 reminders_enabled INTEGER NOT NULL DEFAULT 0 CHECK(reminders_enabled IN (0,1)),
 quiet_start_minute INTEGER CHECK(quiet_start_minute BETWEEN 0 AND 1439), quiet_end_minute INTEGER CHECK(quiet_end_minute BETWEEN 0 AND 1439),
 reminder_cap INTEGER NOT NULL DEFAULT 1 CHECK(reminder_cap BETWEEN 0 AND 2),
 adaptive_enabled INTEGER NOT NULL DEFAULT 0 CHECK(adaptive_enabled IN (0,1)),
 suggested_floor_minutes INTEGER NOT NULL DEFAULT 90 CHECK(suggested_floor_minutes BETWEEN 1 AND 1440)
);
INSERT INTO wellbeing_preferences(user_id) SELECT id FROM user_profile;
CREATE TRIGGER trg_wb_preferences AFTER INSERT ON user_profile
BEGIN
 INSERT INTO wellbeing_preferences(user_id) VALUES(NEW.id);
END;
CREATE TABLE wellbeing_reminders (
 user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, usage_date TEXT NOT NULL CHECK(date(usage_date,'+0 days') IS usage_date), slot INTEGER NOT NULL CHECK(slot IN (1,2)), kind TEXT NOT NULL CHECK(kind IN ('GOAL','STREAK')),
 claimed_at_ms INTEGER NOT NULL, sent_at_ms INTEGER, PRIMARY KEY(user_id,usage_date,slot), UNIQUE(user_id,usage_date,kind)
);
CREATE TABLE wellbeing_streaks (
 user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, kind TEXT NOT NULL CHECK(kind IN ('CONSISTENCY','DISCIPLINE')), current_days INTEGER NOT NULL DEFAULT 0 CHECK(current_days>=0),
 longest_days INTEGER NOT NULL DEFAULT 0 CHECK(longest_days>=current_days), last_qualified_date TEXT,
 evaluated_through TEXT, PRIMARY KEY(user_id,kind)
);
CREATE TABLE wellbeing_rewards (
 id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=36 AND id GLOB '????????-????-4???-[89ab]???-????????????' AND length(replace(id,'-',''))=32 AND replace(id,'-','') NOT GLOB '*[^0-9a-f]*'), user_id TEXT NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE, kind TEXT NOT NULL CHECK(kind IN ('CONSISTENCY','DISCIPLINE')), milestone INTEGER NOT NULL CHECK(milestone IN (3,7,15,30,50,100,365)),
 earned_date TEXT NOT NULL CHECK(date(earned_date,'+0 days') IS earned_date),
 points INTEGER NOT NULL CHECK(points=(CASE milestone WHEN 3 THEN 5 WHEN 7 THEN 10 WHEN 15 THEN 20 WHEN 30 THEN 40 WHEN 50 THEN 60 WHEN 100 THEN 100 ELSE 365 END)*(CASE kind WHEN 'DISCIPLINE' THEN 2 ELSE 1 END)),
 awarded_at_ms INTEGER NOT NULL, celebrated_at_ms INTEGER, UNIQUE(user_id,kind,milestone)
);
CREATE INDEX idx_wb_uncelebrated ON wellbeing_rewards(user_id,awarded_at_ms) WHERE celebrated_at_ms IS NULL;
CREATE TRIGGER trg_wb_reward BEFORE INSERT ON wellbeing_rewards
WHEN NOT EXISTS(SELECT 1 FROM wellbeing_streaks WHERE user_id=NEW.user_id AND kind=NEW.kind AND longest_days>=NEW.milestone)
BEGIN
 SELECT RAISE(ABORT,'Missing streak');
END;
CREATE TRIGGER trg_wb_reward_fixed BEFORE UPDATE ON wellbeing_rewards
WHEN OLD.celebrated_at_ms IS NOT NULL OR NEW.celebrated_at_ms IS NULL OR NEW.id<>OLD.id OR NEW.user_id<>OLD.user_id OR NEW.kind<>OLD.kind OR NEW.milestone<>OLD.milestone OR NEW.points<>OLD.points OR NEW.earned_date<>OLD.earned_date OR NEW.awarded_at_ms<>OLD.awarded_at_ms
BEGIN
 SELECT RAISE(ABORT,'Invalid award change');
END;
