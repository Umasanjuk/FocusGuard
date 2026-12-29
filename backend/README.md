# FocusGuard backend · Step 2.5

Run commands in `focus-guard-monorepo/backend`. The API and its Alembic revisions are self-contained. The API provides readiness, registration, login, refresh rotation, authenticated profile access, offline delta sync and private study quizzes.

## Local Docker setup

Use Docker Compose with a Linux container engine. To initialize a new local environment in PowerShell, generate separate passwords once. Keep the resulting .env file private. Changing its password later does not rotate an existing database password.

```powershell
if (Test-Path .env) { throw 'Keep the existing .env and verify it against .env.example' }
$names = 'POSTGRES_PASSWORD','TEST_DB_PASSWORD','CONTACT_ENCRYPTION_KEY','EMAIL_LOOKUP_KEY','JWT_SIGNING_KEY'
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
try {
    $entries = foreach ($name in $names) {
        $bytes = New-Object byte[] 32
        $rng.GetBytes($bytes)
        "$name=" + [BitConverter]::ToString($bytes).Replace('-', '')
    }
    ($entries + 'CORS_ORIGINS=[]') | Set-Content -Encoding ASCII .env
} finally { $rng.Dispose() }
docker compose config --quiet
docker compose up --build --wait
Invoke-RestMethod http://127.0.0.1:8000/api/v1/health
```

The API waits for the PostgreSQL TCP health check, migrates the development database to head, and starts Uvicorn. Only the loopback API port is published. Swagger UI is at [API docs](http://127.0.0.1:8000/api/v1/docs) and the [OpenAPI contract](http://127.0.0.1:8000/api/v1/openapi.json) is machine-readable. A ready database returns HTTP 200 and `{"status":"ok","database":"ready"}`. A missing, outdated or unreachable database returns HTTP 503 without connection details.

Stop development with `docker compose down`. The named development volume persists. The Compose configuration is for local use. Use separate migration and least-privilege runtime roles, managed secrets and TLS for deployment.

## Isolated verification

```powershell
docker compose --profile test config --quiet
docker compose --profile test run --build --rm tests
docker compose --profile test stop db-test
```

The test service depends only on db-test. PostgreSQL uses a private test network, a separate password, the role and database `focusguard_test`, and temporary storage. The runner checks the test identity before executing the destructive migration round trip. Pytest ignores the development .env and generates ephemeral keys. Schema tests roll back their transactions. Auth tests use independent committed transactions and remove their own test accounts and sessions during teardown.

For a native Python 3.12 environment with uv and a **disposable** PostgreSQL 16 cluster, run `uv sync --frozen`. Set POSTGRES_HOST, POSTGRES_PORT, POSTGRES_DB, POSTGRES_USER and POSTGRES_PASSWORD in this shell. Use test-only credentials. Uvicorn also requires the three authentication keys in .env or the environment. Never downgrade a database containing work you need to retain.

```powershell
if ($env:POSTGRES_DB -ne 'focusguard_test' -or $env:POSTGRES_USER -ne 'focusguard_test') { throw 'Test database required' }
uv run --frozen alembic upgrade head
uv run --frozen alembic downgrade -1
uv run --frozen alembic upgrade head
uv run --frozen alembic check
uv run --frozen pytest -q
uv run --frozen ruff check .
uv run --frozen uvicorn app.main:create_app --factory --host 127.0.0.1 --port 8000
```

## Schema contract

Revision 0001 creates seven tables with UUID v4 keys. The built-in catalog is a frozen copy of the 600 Phase 1 questions with their original identifiers. Keep this snapshot immutable and use new revisions for future changes.

The database validates timezones against PostgreSQL's installed timezone names, defaults to UTC, and stores usage_date as a local date. It guards completed registration, record ownership, schedule links, and server-controlled timestamps. 

Revision 0002 adds a unique email digest, password hash and refresh token table. Existing profiles without credentials remain unlinked. The API refuses collisions with existing profile IDs. Downgrading this revision deletes password hashes, lookup digests and session history. Run the round trip on disposable data only.

## Authentication contract

All operations use JSON under `/api/v1`. Send bearer access tokens in the Authorization header for profile calls.

| Method and path | Contract |
| --- | --- |
| POST /auth/register | Supply full_name, email, international phone_number including +, age 5–120 and a 12–256 character password. timezone defaults to UTC. Optional profile_id preserves the offline UUID v4. Returns 201 with a token pair. Duplicate ID or normalized email returns 409. |
| POST /auth/login | Send email and password. Valid login creates an independent session. Unknown accounts and incorrect passwords return the same 401. |
| POST /auth/refresh | Send refresh_token once. Replace both client tokens together and serialize refreshes. Reuse revokes that family's refresh and access authorization, including a successor issued concurrently. Sign in again if a refresh response is lost. |
| GET /profile/me | Returns id, full_name, normalized email, phone_number, age, protection_mode, is_onboarding_complete and timezone. |
| PATCH /profile/me | Supply one or more of full_name, phone_number and timezone. Including age, protection_mode or is_onboarding_complete returns 403 even when unchanged. Other unknown fields return 422. |

Each token response contains profile_id, access_token, refresh_token, token_type and expires_in (access lifetime in seconds). Access JWTs expire after 15 minutes. Each refresh JWT expires after 30 days. Each successful login starts a separate family. Only SHA-256 token hashes are retained. Revoked rows must remain available while their family can still rotate.

Contact columns use a version byte, a 12-byte random nonce and AES-256-GCM ciphertext with an authentication tag bound to the profile ID and field name. Lookup uses HMAC-SHA256 over the trimmed, lowercased email. Passwords use Argon2id. Keep all three keys independent and persistent. Existing Step 2.1 installations can add the three missing auth keys to their current .env without replacing database credentials. Back up keys separately. Changing encryption or lookup keys requires a coordinated data migration.

This step does not verify ownership of an email address or telephone number. Before public deployment, configure transport security, request throttling and account verification. The Flutter integration is scheduled for Step 2.5.


## Synchronization · revision 0003

Use the access token on both endpoints. Each request is scoped to its authenticated account. An optional user_id at the top level or on a row must match that account. The profile is read-only through sync.

### POST /api/v1/sync/push

Send 1–200 distinct UUID v4 records per transaction across app_limits, focus_schedules, schedule_apps, daily_usage_logs and unlock_attempts. Include parent rules before or in the same batch as their dependents. Omit empty collections. Send full records for edits. SQLite flags can be booleans or integer 0/1. Only PENDING records should be sent. The status field may be omitted.

```json
{
  "app_limits": [
    {
      "id": "4276cd68-f0e2-405a-9fc6-2482a9701809",
      "package_name": "example.video",
      "app_label": "Video",
      "daily_limit_minutes": 15,
      "extension_minutes": 5
    }
  ],
  "daily_usage_logs": [
    {
      "id": "f2aa8dfa-52d3-4cc9-9f9e-6601f23874ca",
      "package_name": "example.video",
      "usage_date": "2026-12-28",
      "used_seconds": 900,
      "lives_remaining": 3
    }
  ]
}
```

- A successful receipt contains all submitted UUIDs in accepted_ids and a client-to-canonical UUID dictionary in id_remappings. A new UUID for an existing account/package, account/package/date or schedule/limit pair becomes a durable alias. Apply remappings to related records atomically. Mark only unchanged acknowledged versions SYNCED. Never acknowledge a failed batch.
- Include the last observed server_updated_at when editing a rule for optimistic concurrency. An identical retry is acknowledged without another write. Without a revision, differing rule values use server arrival order. Device created_at and updated_at never drive the cursor.
- To remove a rule or link, send its id and a non-null ISO timestamp in deleted_at. PostgreSQL assigns the actual deletion time. Parent deletions tombstone related links. Tombstones are final. A stale edit cannot revive a deleted rule.
- Usage merges retain the maximum elapsed duration including millisecond remainders, minimum lives, either hard lock, and latest non-null UTC cooldown. Zero lives and a hard lock each imply the other. Device boot, elapsed-time, checkpoint and pending-offer fields are not shared. Optional device_id is informational and is not used for authorization.
- Send attempts with id, package_name, usage_date, question_id, selected_option and attempted_ms (UTC epoch milliseconds). Keep each day's attempts in chronological order across batches. Send newly earned attempts with their usage snapshot before sending later snapshots. The server orders events within a batch and grades them against the built-in or owner-scoped private answer key, current rule, time consumed, cooldown, lives and difficulty. Aggregated client credits never grant time. A changed attempt is forbidden. A new attempt at or before the latest accepted event time for that app and day conflicts. Future attempts need a retry after clock correction. This checks consistency of reported offline events. It cannot independently observe phone activity or prove a person answered a particular question.
- HTTP 401 requires authentication. HTTP 403 indicates a forbidden reference, protected field or ledger change. HTTP 409 requires reconciliation with current state. HTTP 422 indicates a malformed batch.

### GET /api/v1/sync/pull

Omit since for the initial snapshot. Send the previous next_cursor as a URL-encoded, timezone-aware ISO timestamp on the next request. Each response includes next_cursor and six collections, including tombstoned rows. The account's database clock advances by at least one microsecond per changed record. Pull takes a shared lock while reading the upper bound and all six collections. The interval is exclusive of since and inclusive of next_cursor. A future cursor falls back to a full snapshot. Save the exact cursor only after applying the entire response locally, including deletions. The response currently has no pagination.

Revision 0003 adds a durable UUID registry, per-account cursors, rule tombstones and PostgreSQL guards for usage and attempt history. The rollback removes remappings and deletion markers. Back up data before any operational rollback. The migration verification commands above are for disposable test databases only.

## Private study quizzes

Keep `MOCK_LLM=true` for offline use. PDFs produce deterministic passage completion questions. Images produce a dimensions question using decoded metadata. Offline mode does no OCR. For live generation, configure `MOCK_LLM=false`, `LLM_API_KEY`, `LLM_MODEL` and an HTTPS `LLM_ENDPOINT` supporting Chat Completions JSON mode and vision. Restart the API. Live mode sends extracted PDF text or the complete original image (including embedded metadata) to the configured provider. Review consent and provider retention before enabling it.

Use the same bearer access token as sync.

- POST `/api/v1/study-notes/upload` accepts one multipart field named `file`. Send PDF, PNG, JPEG or WebP with the matching MIME type. The file limit is 10 MiB plus a separate 64 KiB allowance for multipart framing. Images must be single-frame and at most 16 megapixels. Invalid media types return 415, malformed files return 422 and oversized uploads return 413.
- A 202 response includes `document_id` and `PROCESSING`. Poll GET `/api/v1/study-notes/{document_id}` for `READY` or `FAILED`. GET `/api/v1/study-notes?limit=25&offset=0` lists newest first (maximum 100). Both return document metadata, a question count, up to three preview questions and a failure reason on failure. Foreign and unknown IDs return 404.
- The worker opens PDFs after acceptance. Damaged, password protected, textless or oversized documents fail with a reason. Split long PDFs at 100 pages or 32,000 extracted characters. A malformed quiz fails as a unit. A single database transaction publishes the questions and ready status.
- GET `/api/v1/sync/pull` includes the owner's generated questions in `question_bank` using the existing cursor. Bundled questions remain on device. Study questions are read-only in sync. Migration 0005 permits the owner's private questions to earn credits under the same difficulty, time, cooldown and life rules as built-ins.

The API closes temporary upload files after reading them. BackgroundTasks holds input in process memory. A worker crash can leave a PROCESSING row and requires re-upload. Use durable queued storage before relying on automatic retries across restarts. Migration 0004 refuses downgrade while study documents exist to protect private data.

## Companion endpoints in revision 0005

Use the same bearer token as sync. Responses are private and sent with no-store. The account timezone governs the following calculations.

- GET `/api/v1/rules/active` returns active daily limits with optional `domains` and the focus windows in effect now. Send up to 32 lower-case hostnames per app limit via sync, without a scheme or path. Each domain shares the associated app budget. Empty lists mean no website mapping. Overnight windows use the start weekday and an exclusive end time. Schedule membership is independent of daily budget activation. Due next-day limits take effect by account date. Downgrading to 0004 drops domain mappings and restores built-in-only grading.
- GET `/api/v1/analytics/insights` reports the seven local calendar dates through today. Time saved estimates the nonnegative net reduction from the previous seven dates for matched, non-partial app/weekday pairs. Missing comparisons contribute zero. Today is still in progress. Rankings include observed usage for the five most used currently restricted packages. Usage dates use the recorded device calendar day. Server event timestamps are converted to the account zone.
- Accuracy is correct answers divided by attempts per level (null without attempts). Two or more attempts between 23:00 inclusive and 04:00 exclusive flag that evening. Streak counts consecutive recorded days ending yesterday under the base budget with no extensions, hard locks or partial records. Historical rule snapshots are unavailable, so streaks use current configured limits.
