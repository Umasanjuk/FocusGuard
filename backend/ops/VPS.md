# FocusGuard 3.3B • Ubuntu VPS operator guide

Prepared for a private adult developer test on a single 2 GiB Ubuntu host. No deployment is implied. Start with mock mode. Do not enable Gemini for the existing all-ages product. [Google's terms](https://ai.google.dev/gemini-api/terms) restrict API clients directed at or likely to be accessed by under-18s. A self-reported age check and paid billing alone do not resolve that restriction. Use a separate restricted adult-only test environment, synthetic content and an eligible region. Review eligibility, consent, data handling and regional restrictions before any production rollout.

## Host checklist

- Create a non-root sudo account and verify SSH key access in a second session. Keep provider console access available. Set PasswordAuthentication no, KbdInteractiveAuthentication no and PermitRootLogin no in an early sshd configuration snippet. Check effective settings with sshd -T, validate with sudo sshd -t and reload ssh only after testing. [Ubuntu SSH](https://ubuntu.com/server/docs/how-to/security/openssh-server/)
- Use a fresh VPS. Allow SSH from your administration IP before enabling UFW. Allow TCP 80 and 443 only for public traffic. Check IPv6 and the provider firewall. Audit published ports separately because [Docker forwarding can bypass UFW](https://docs.docker.com/engine/network/packet-filtering-firewalls/).
- Install Docker Engine, Docker Compose 2.24.4+ and Python 3. Enable unattended security updates, schedule reboots and monitor free space, OOM events and backup failures. Keep Docker control and the repository root-only. Check pinned image digests before rollout. Production services use local log rotation at three 10 MB files per service. Avoid verbose HTTP logging, body capture and expanded Compose output.
- Point the API DNS name at this server. Publish AAAA only with working IPv6. Caddy uses [automatic HTTPS](https://caddyserver.com/docs/automatic-https) and persistent certificate volumes. No CDN in front of this configuration. Caddy overwrites incoming forwarded headers. Uvicorn trusts only Caddy's fixed edge address. Change both addresses together if the subnet overlaps the host.
- Copy the backend source to /opt/focusguard/backend excluding .env, .local, virtual environments, caches, dumps and development data. Use a root shell for the remaining Linux commands. In a VPS dashboard open the protected SSH console. Use the same variable names in a private host secret manager if available. Never paste secrets into a support ticket, build argument, URL, shell command or Flutter define.

~~~bash
cd /opt/focusguard/backend
umask 077
test ! -e .env && install -m 600 .env.example .env
sudoedit .env
export COMPOSE_FILE=docker-compose.yml:docker-compose.prod.yml
docker compose config --quiet
~~~

Set API_DOMAIN to the DNS name without scheme, port or path. Generate POSTGRES_PASSWORD, APP_DB_PASSWORD, CONTACT_ENCRYPTION_KEY, EMAIL_LOOKUP_KEY and JWT_SIGNING_KEY separately in a password manager, each 32 random bytes encoded as 64 hex characters. Reserve TEST_DB_PASSWORD for an isolated test environment. Leave ALLOWED_ORIGINS=[] for native-only use. Browser origins must be a JSON list of exact HTTPS origins without paths, wildcards or trailing slashes. Keep MOCK_LLM=true and GEMINI_API_KEY empty initially.

## First startup after approval

Use the COMPOSE_FILE export in every production shell. Never use the base file alone on this host. Startup uses an isolated migration container with owner privileges and a separate restricted API database login. Run the role creation only once. At the two hidden password prompts paste the exact APP_DB_PASSWORD from the secret manager.

~~~bash
docker compose build migrate api
docker compose up -d --wait db
docker compose run --rm --no-deps migrate
docker compose exec db psql -U focusguard -d focusguard -v ON_ERROR_STOP=1 -c 'CREATE ROLE focusguard_api LOGIN'
docker compose exec db psql -U focusguard -d focusguard -c '\password focusguard_api'
docker compose exec -T db psql -U focusguard -d focusguard -v ON_ERROR_STOP=1 < ops/runtime.sql
docker compose up -d --wait
docker compose ps
docker compose exec -T api alembic current
read -r -p 'API hostname: ' domain
curl --fail --silent --show-error "https://$domain/api/v1/health"
~~~

Expect 0008 (head), status ok and database ready. Confirm only Caddy publishes TCP 80 and 443. PostgreSQL uses an internal network and FastAPI has no host port. The migration job can exit successfully. Reapply ops/runtime.sql after later migrations introduce new tables. Monitor /api/v1/health externally and alert on 503. Check login, refresh, sync, rule restoration and mock upload before switching providers.

## AI Studio and one real test

1. Create a dedicated restricted Gemini API key in Google AI Studio. Keep it server-side. Free-tier latency and quotas vary and Google may use unpaid content to improve products. Use synthetic data only. Enable Paid Tier billing and provider-side project quotas, spending alerts and abuse monitoring before any eligible real-user use. Confirm eligibility separately.
2. Edit .env privately. Set GEMINI_API_KEY, GEMINI_MODEL=gemini-3.5-flash-lite, GEMINI_PDF_RESOLUTION=low and MOCK_LLM=false. Choose medium or high for scans only after measuring cost. Recompute AI_ATTEMPT_CENTS conservatively from the selected model's current [pricing](https://ai.google.dev/gemini-api/docs/pricing), maximum 100 PDF pages at selected resolution, prompt and up to 4096 output tokens. Set AI_DAILY_CENTS to at least two reservations. For one controlled test, set UPLOAD_GLOBAL_DAY=1 on a fresh instance and the budget to twice the per-attempt ceiling. No live mode starts with zero budget. Mock uploads also use the global count, so allow for prior same-day tests.
3. Run the following commands. A restart alone does not reload Compose environment variables.

~~~bash
docker compose config --quiet
docker compose up -d --no-deps --force-recreate --wait api
docker compose exec -T api python -c "from app.core.config import Settings; assert not Settings().mock_llm"
curl -fsS "https://$domain/api/v1/health"
~~~

4. On a private, approved adult test account use Profile → Account & cloud sync → Upload study notes. Select one original one-page synthetic PDF or image under 10 MiB, with no personal information. Sync Now after processing. Confirm READY with 1–5 valid questions, repeat sync without duplicates, and check another account cannot see them. Check provider usage separately. To disable live calls set MOCK_LLM=true, remove the API key and recreate the API as above.
5. The [Gemini Interactions](https://ai.google.dev/gemini-api/docs/structured-output) adapter sends original file bytes including embedded metadata, requests store=false, minimal thinking and JSON Schema output. Google retention terms still apply. The server independently validates every question. A single retry is allowed on transient network errors, timeout, 429, 502, 503 or 504. Long retry windows fail safely. The provider deadline is 60 seconds. Interrupted rows over ten minutes old become FAILED at startup or on the next one-minute sweep. The owner must re-upload to retry. There is no stored raw-file queue or automatic rebilling on restart.

## Limits and memory

All counters are PostgreSQL-backed fixed UTC windows, with keyed subject identifiers. HTTP 429 includes Retry-After. IP limits count requests before body parsing. User limits count validated auth identities or authenticated upload attempts, including failed submissions. Login and registration share normalized email buckets. Refresh uses a verified user ID, with IP limits on invalid tokens. Global and spend reservations commit with accepted jobs. Each live job reserves two attempts up front, without refunds for failure or an unused retry. This limits reserved cost, not actual vendor invoices. Revisit the ceiling before changing models, input limits or pricing.

| Scope | Per minute | Per UTC day |
| --- | ---: | ---: |
| Auth per IP | 60 | 1500 |
| Auth per identity | 10 | 200 |
| Upload per IP | 15 | 100 |
| Upload per user | 8 | 20 |
| Accepted uploads across accounts | — | 500 |

Adjust the named variables in .env.example for shared school networks. Keep one Uvicorn worker and two simultaneous uploads on the initial 2 GiB host. Caddy allows 10 MiB plus 64 KiB multipart overhead. FastAPI enforces 10 MiB per file and validates file bytes. Images are single-frame up to 16 megapixels. Mock PDF extraction allows 32,000 text characters. Track container memory with docker stats, especially with PDF and image jobs running together.

The server returns at most 200 rows per page. The regression profile uses 1,000 synthetic limits over five authenticated pulls. Peak traced Python allocation was about 1.17 MiB on the test host, excluding native buffers and baseline process memory. Flutter aggregates all pages before one SQLite commit. A standalone Dart VM probe retaining decoded 200-row pages of synthetic app limits measured incremental heap of about 2.1 MiB at 1,000 rows, 6.6 MiB at 5,000 and 12.4 MiB at 10,000 after GC. These are illustrative measured samples, not device guarantees. Larger quiz rows and domain lists cost more. Keep the 200-row server cap, flag initial downloads exceeding 25 pages or 5 MiB decoded JSON for device profiling, and use frequent incremental sync. These are operational thresholds, not enforced client truncation. Before broad high-volume access, stage pages on disk in dependency order and advance the cursor only after the complete merge.

## Daily backups and restoration

Use the supplied paths under /opt/focusguard/backend and a protected encrypted filesystem. The timer verifies every custom-format archive in a uniquely named scratch database before pruning generated archives older than 14 days. It does not copy archives off-site. Configure a separate encrypted off-host copy with restore testing, escrow contact and lookup keys independently, monitor disk space and alert on timer failure.

~~~bash
install -m 644 ops/focusguard-backup.service ops/focusguard-backup.timer /etc/systemd/system/
systemctl daemon-reload
systemctl start focusguard-backup.service
systemctl enable --now focusguard-backup.timer
systemctl list-timers focusguard-backup.timer
journalctl -u focusguard-backup.service -n 12
~~~

For an incident, freeze writes and preserve the existing volume. Run the following from the backend directory with COMPOSE_FILE exported. Select a trusted 0008 archive explicitly. Restore into a fresh database first. Never overwrite an active database or use down -v.

~~~bash
read -r -p 'Trusted archive path: ' archive
python3 ops/backup.py --verify "$archive"
docker compose exec -T db createdb -U focusguard -T template0 fg_recovery &&
docker compose exec -T db pg_restore -U focusguard -d fg_recovery --no-owner --no-acl --exit-on-error < "$archive"
docker compose exec -T db psql -U focusguard -d fg_recovery -c 'SELECT version_num FROM alembic_version' -c 'SELECT count(*) FROM user_profile'
~~~

Validate counts against the backup inventory. For actual recovery provision a separate isolated stack and fresh volume, create an empty focusguard database using the db service only, restore the trusted archive there with the same pg_restore command targeting focusguard, recreate the runtime role and grants and supply the original data keys. Verify decryption, sign-in, history, ownership and health before approved traffic cutover. Keep the prior volume offline for rollback.

## Rotation and rollback

- Rotate Gemini keys by deploying the replacement, running an approved synthetic check and revoking the old key. Rotate each database login with psql's hidden password prompt and update the host secret in the same maintenance window.
- JWT key changes invalidate signed tokens. Coordinate user reauthentication and explicit refresh revocation. Contact key changes require a verified re-encryption migration. Email lookup key changes require normalized HMAC reindexing and quota continuity planning. Back up and test original keys before either operation. Never regenerate data keys on restart.
- Before each release record the prior image identifiers, verify a backup and record the migration head. For rollback to 0007, block ingress, stop Caddy and the API, then run the following with the 0008 migration image.

~~~bash
docker compose stop caddy api
python3 ops/backup.py
docker compose run --rm --no-deps migrate alembic downgrade 0007
docker compose run --rm --no-deps migrate alembic current
~~~

This drops the counters and pending-job index. Preserve the verified archive, keep live AI disabled and restore the matching 0007 API and its original environment. Use a reviewed override to retain private networking and the restricted role. Do not run the 0008 migration service again during rollback. Recheck health and smoke tests before restoring ingress.

## Android build after approval

Run in PowerShell from focus-guard-monorepo/mobile. Enter only the trusted HTTPS origin, without /api/v1. The host and signing key must match the intended test environment. Never pass the Gemini key to Flutter.

~~~powershell
$origin = Read-Host 'HTTPS API origin'
if ($origin -notmatch '^https://[a-zA-Z0-9.-]+$') { throw 'Expected HTTPS origin' }
Invoke-RestMethod "$origin/api/v1/health"
flutter build apk --debug "--dart-define=FOCUSGUARD_API=$origin"
flutter build apk --release "--dart-define=FOCUSGUARD_API=$origin"
~~~

Use the debug build for staging. Release signing is not configured in this repository. Supply a separately managed release-signing workflow and verify the signed artifact before distribution. Do not replace an installed debug app with a differently signed build. This guide does not authorize installation.
