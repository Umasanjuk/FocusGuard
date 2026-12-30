-- Run as the migration owner after creating focusguard_api.
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT CONNECT ON DATABASE focusguard TO focusguard_api;
GRANT USAGE ON SCHEMA public TO focusguard_api;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO focusguard_api;
GRANT INSERT, UPDATE ON user_profile, refresh_tokens, app_limits, focus_schedules,
    schedule_apps, daily_usage_logs, study_documents TO focusguard_api;
GRANT INSERT ON sync_identities, unlock_attempts, study_sessions, question_bank TO focusguard_api;
GRANT INSERT, UPDATE, DELETE ON quota_buckets TO focusguard_api;
