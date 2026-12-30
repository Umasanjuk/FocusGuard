# FocusGuard backend · Step 3.3A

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
    ($entries + 'CORS_ORIGINS=[]' + 'MOCK_LLM=true') | Set-Content -Encoding ASCII .env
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
- To remove a rule or link, send its id and a non-null ISO timestamp in deleted_at. PostgreSQL assigns the actual deletion time. Parent deletions tombstone related links. Only explicitly restored app limits can return. A stale edit cannot revive a deleted rule.
- Usage merges retain the maximum elapsed duration including millisecond remainders, minimum lives, either hard lock, and latest non-null UTC cooldown. Zero lives and a hard lock each imply the other. Device boot, elapsed-time, checkpoint and pending-offer fields are not shared. Optional device_id is informational and is not used for authorization.
- Send attempts with id, package_name, usage_date, question_id, selected_option and attempted_ms (UTC epoch milliseconds). Keep each day's attempts in chronological order across batches. Send newly earned attempts with their usage snapshot before sending later snapshots. The server orders events within a batch and grades them against the built-in or owner-scoped private answer key, current rule, time consumed, cooldown, lives and difficulty. Aggregated client credits never grant time. A changed attempt is forbidden. A new attempt at or before the latest accepted event time for that app and day conflicts. Future attempts need a retry after clock correction. This checks consistency of reported offline events. It cannot independently observe phone activity or prove a person answered a particular question.
- HTTP 401 requires authentication. HTTP 403 indicates a forbidden reference, protected field or ledger change. HTTP 409 requires reconciliation with current state. HTTP 422 indicates a malformed batch.

### GET /api/v1/sync/pull

Omit since for the initial snapshot. Send the previous next_cursor as a URL-encoded, timezone-aware ISO timestamp on the next request. Each response includes next_cursor and seven collections, including tombstoned rows. The account's database clock advances by at least one microsecond per changed record. Pull takes a shared lock while reading the upper bound and all seven collections. The interval is exclusive of since and inclusive of next_cursor. A future cursor falls back to a full snapshot. Save the exact cursor only after applying the entire response locally, including deletions. Use limit=1..200 (default 200 total rows across collections). While has_more is true request the next page with since=next_cursor. Apply related rows in dependency order.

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

## Study history (0006)

The server accepts terminal summaries only. UTC millisecond timestamps and cycle lengths reconstruct focus periods without transferring runtime checkpoints. The seven-day window starts at local midnight six dates ago. Sessions, strikes and answers belong to their local end date. Verified elapsed focus is clipped to that window, with overlapping milliseconds assigned to the earlier interval (UUID breaks ties). Unverified sessions contribute no time. A pure day requires only verified completions with known zero strikes. An empty today preserves yesterday's streak. The strike count is null if any weekly session lacks coverage.

## Reactivation (0007)

Only the owner can restore an app limit. Send the canonical ID, package and full desired limit in app_limits on POST /api/v1/sync/push, with reactivate=true and server_updated_at copied exactly from the observed tombstone. Omit deleted_at. A normal push, an alias, a missing target or a different deletion revision cannot revive it. PostgreSQL compares the owner, identity and revision under the account lock. The one-use transaction flag allows only that row through the trigger. Restoration advances the account cursor and leaves schedule links deleted. A lost receipt can be reconciled by pulling the active row. On 409 refresh the deletion and ask the owner again. Never retry automatically with a fresh revision.

## Private Vivo test on Windows

Use the existing ignored .env. For a new workspace use the generator above once. Keep MOCK_LLM=true, no provider key, and CORS_ORIGINS=[]. Check Docker Desktop is running Linux containers on WSL2 first. If Windows reports WSL missing, install WSL with administrator approval (wsl --install --no-distribution), reboot if prompted, then enable the WSL2 engine in Docker Desktop. No public port forwarding is needed.

From focus-guard-monorepo/backend in PowerShell:

~~~powershell
wsl --status
docker info --format '{{.ServerVersion}}'
docker compose config --quiet
docker compose up --build --wait
docker compose exec -T api alembic current
docker compose exec -T api python -c "from app.core.config import Settings; assert Settings().mock_llm"
Invoke-RestMethod http://127.0.0.1:8000/api/v1/health
~~~

Expect 0007 (head), status ok and database ready. Never paste expanded Compose output into a ticket. The API service migrates before startup. The database has no published port.

Install Tailscale on the PC and Vivo, sign in to the same private tailnet, enable HTTPS certificates and restrict tailnet access to the test devices. Check for an existing Serve handler before using port 443. Use a non-sensitive PC DNS name since certificate names can appear in public transparency logs. Use [Tailscale Serve](https://tailscale.com/docs/reference/tailscale-cli/serve) only. Do not enable Funnel.

~~~powershell
tailscale serve status
tailscale serve --bg http://127.0.0.1:8000
$origin = 'https://' + ((tailscale status --json | ConvertFrom-Json).Self.DNSName.TrimEnd('.'))
Invoke-RestMethod "$origin/api/v1/health"
Write-Output "$origin/api/v1/health"
Set-Location ../mobile
flutter run -d 10BE8Q1B2B000ZA "--dart-define=FOCUSGUARD_API=$origin"
~~~

Check the printed health URL in the phone browser first. The last command is for the owner to run when ready to update the debug app with the same signing key. Stop if a signing mismatch appears. Do not uninstall. The app requires a trusted HTTPS origin at build time and scopes its stored session to that origin. Rebuild when the origin changes.

1. Open Profile → Account & cloud sync. On an empty local backend choose Link this profile using a unique test password of at least 12 characters. On a previously linked account choose Sign in with the matching profile. Tap Sync Now. For a second device use Restore during fresh onboarding against the same origin and account.
2. Complete a short study session, answer recall or choose New Session to skip it, and tap Sync Now. Sync the second device and reopen Insights on both. Compare weekly focus and completed sessions, allowing for existing profile history. XP stays local.
3. Create a disposable limit, sync both devices, then delete it immediately on A and sync A. A stale edit from B should conflict. Sync B again to receive deletion. Re-add on A, sync, then choose Restore to cloud and confirm the deletion time. Sync B to see the restored limit. Old schedules stay removed. To test a stale confirmation, have B restore then delete and sync again before A confirms the older deletion. A must see conflict and review the new revision.
4. Upload a text PDF under 10 MiB through Upload study notes. Sync again after processing. Expect READY with 1–5 questions. Check the count is stable on repeat sync. A blank PDF should show FAILED. Use synthetic notes only.
5. Stop this test handler with tailscale serve --https=443 off if it was dedicated to this test. Run docker compose down from backend to retain the database volume.

## Backup and restore drill

From backend with Compose running, schedule the first command nightly using Windows Task Scheduler with the backend directory as the working directory. Alert on nonzero exit or missing verified backups.

~~~powershell
python ops/backup.py
$archive = Get-ChildItem .local/backups/*.dump | Sort-Object LastWriteTime -Descending | Select-Object -First 1
python ops/backup.py --verify $archive.FullName
~~~

The helper runs pg_dump -Fc, streams binary data without PowerShell redirection, restores with pg_restore --exit-on-error --no-owner --no-acl into a unique scratch database, checks revision 0007, 600 built-ins and study table readability, then drops only its own scratch database. Only verify trusted archives. Treat .partial files and failed checks as unusable. Encrypt the backup directory and off-host copies, enforce retention, and escrow encryption keys separately. For recovery restore to a fresh isolated database first, verify counts and account decryption with the original keys, then switch traffic after approval. Never restore over the active volume.

## 3.3B release gates

- Keep live generation off until disclosure, consent, provider retention and egress controls are reviewed. For MOCK_LLM=false inject LLM_API_KEY from a secret manager, set LLM_ENDPOINT to an approved HTTPS chat-completions URL without credentials or query secrets and LLM_MODEL to a tested vision model supporting JSON output. Check synthetic PDF and image requests, invalid JSON, timeout, 401 and 429. Surface safe FAILED messages only. Redact headers, provider bodies, tokens and uploads from proxies and logs.
- Enforce 10 MiB per file plus 64 KiB multipart overhead. Current caps are 100 PDF pages, 32,000 extracted characters and a single 16-megapixel image. Budget for base64 expansion. Provider timeout is 45 seconds with a 60-second generation deadline. Before release configure per-user and IP upload quotas, concurrent job limits, request timeouts and spending alerts. Return 429 with Retry-After. These rate controls and durable recovery for interrupted background jobs are pending.
- Terminate HTTPS at a trusted proxy, restrict forwarded headers and database ingress, enable certificate renewal and use explicit browser origins only. Native clients need no CORS allowlist. Protect auth endpoints with rate limits. Pin tested container images and deploy migrations once with a separate privileged role.
- Rotate JWT keys with coordinated expiry or planned reauthentication and refresh-token revocation. For contact key rotation, retain old keys, re-encrypt and verify each row before retirement. Recompute normalized email HMAC indexes with collision checks during a controlled write freeze. Never replace these keys in place without data migration. Rotate PostgreSQL credentials in PostgreSQL and the secret store together.
- Before rollout record image digests and a verified backup. Test pagination with large accounts, especially older clients which only process one page per sync and may not handle cross-page dependencies. Updated Flutter buffers a full delta in memory before applying it atomically. Measure memory before high-volume rollout.
- For rollback pause writes, take a fresh backup, stop the API and use the 0007 image to run docker compose run --rm --no-deps api alembic downgrade 0006 before restoring the prior 0006 API image. This reinstates final tombstones without undoing already accepted restorations. Do not restart the newer image after downgrade. Check readiness, sign-in, sync and history before reopening traffic.
