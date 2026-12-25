# Paperdeck Push Server – implementation spec

Optional, lightweight backend. The mobile app works fully without it. It watches one or more Paperless-ngx
instances, evaluates notification rules/reminders and delivers privacy-preserving push messages to mobile devices via APNs (iOS), FCM (Android),
**UnifiedPush** (WebPush-encrypted, any distributor such as ntfy) or directly to an **ntfy** topic.
It must NOT keep a copy of the Paperless document database.

## Stack
Python 3.13, FastAPI, Uvicorn, SQLAlchemy 2 (sync engine is fine, run blocking DB work in threadpool),
Alembic migrations in `push-server/migrations/`, Pydantic v2 / pydantic-settings, httpx (async) for Paperless +
delivery, `cryptography` (Fernet for secrets at rest), `pywebpush` (RFC 8291 aes128gcm + optional VAPID) for
UnifiedPush, Jinja2 for the admin UI (no JS build step; small vanilla JS only), `segno` for QR codes,
APScheduler **or** plain asyncio loops for scheduling. Package/deps via `pyproject.toml` (uv) **and** a generated
`requirements.txt` (pinned) for the Docker build. Tests: pytest, pytest-asyncio, respx, httpx TestClient.
Lint: ruff. Default DB SQLite at `/data/paperdeck.db`; `DATABASE_URL` may point to PostgreSQL (psycopg 3).

## Configuration (env, see `.env.example`)
`PAPERDECK_DATA_DIR` (/data), `DATABASE_URL`, `PAPERDECK_SECRET_KEY` (optional; if missing a random key is
generated once into `$DATA_DIR/secret.key`, 0600 – never hard-code), `PAPERDECK_ADMIN_USER` (admin),
`PAPERDECK_ADMIN_PASSWORD` (optional; if unset on first start, generate a random one, write it to
`$DATA_DIR/initial-admin-password.txt` 0600 and log only the file path), `PAPERDECK_PUBLIC_URL` (used for webhook
URLs and pairing QR), `PAPERDECK_LOG_LEVEL`, `PAPERDECK_LOG_JSON` (true), `PAPERDECK_DEFAULT_POLL_SECONDS` (300),
`PAPERDECK_NTFY_URL` / `PAPERDECK_NTFY_TOKEN` (optional default ntfy server), `PAPERDECK_UPDATE_REPO`
(`daschmidt1994/paperdeck`), `PAPERDECK_UPDATE_TOKEN` (optional, for private repos),
`PAPERDECK_TRUSTED_PROXIES`, `PAPERDECK_SESSION_COOKIE_SECURE` (auto from public URL scheme).

## Data model (keep it small)
- `users` (username, password hash argon2/bcrypt via `passlib`-free implementation e.g. `argon2-cffi`,
  is_admin, locale)
- `api_tokens` (user, name, sha256 hash, prefix for display, created, last_used, revoked) – Bearer auth for the app
- `instances` (owner user, name, base_url, encrypted paperless API token, encrypted extra headers JSON,
  custom CA PEM, verify_tls, poll_interval, enabled, webhook_secret (random, hashed + shown once / re-roll),
  paperless_version, last_ok, last_error, state JSON: last_seen_doc_id, modified watermark, failed-task watermark,
  reachable flag)
- `doc_snapshots` minimal per-document state only for change detection (instance, doc_id, tag ids, correspondent,
  document_type, modified) – prune entries untouched for N days; never titles or content
- `devices` (user, name, platform, transport `unifiedpush|ntfy|apns|fcm`, encrypted native registration token and APNs environment, endpoint URL, webpush p256dh + auth (encrypted),
  ntfy topic/server/token (encrypted), instance subscriptions, lock-screen privacy level, quiet hours, enabled,
  last_success, failure_count)
- `rules` (user, instance or all, name, enabled, trigger event types, condition tree JSON with AND/OR groups over:
  tags any/all/none, correspondent in, document_type in, storage_path in, custom field (id, operator, value),
  priority low/default/high/urgent, notification channel id, quiet-hours override)
- `reminders` (user, instance, kind: `custom_field_date` (date custom field + offset days, e.g. due in 3 days /
  overdue / contract ends in 30 days / notice period), `inbox_age` (inbox docs older than N days),
  `custom` (one-off datetime or recurring daily/weekly/monthly/yearly, optional doc_id), filter conditions,
  repeat interval for still-open items, enabled, last_fired)
- `events` (instance, type, doc_id nullable, dedup_key UNIQUE, payload JSON with ids only, created) – history
- `deliveries` (event, device, status pending|sent|failed|suppressed, attempts, next_attempt_at, last_error,
  read_at) – retry with exponential backoff (max attempts configurable), read/unread status settable by the app
- `error_log` (time, component, message – sanitized, no secrets) for the admin "error log" page
- `settings` key/value

## Event sources
1. **Webhook** `POST /api/v1/hooks/paperless/{instance_id}` – called by a Paperless workflow action of type
   `4` (Webhook, fields `url`, `use_params`, `as_json`, `params`, `body`, `headers`, `include_document` – see the
   OpenAPI schema `WorkflowActionWebhook`). Auth: header `X-Paperdeck-Secret` (constant-time compare with the
   instance webhook secret hash). Never set `include_document`. Body: JSON with Paperless workflow placeholders –
   **verify the placeholder names against the official docs/source** (https://docs.paperless-ngx.com/usage/#workflows
   , "Workflow placeholders"); the server must only rely on the document id (derive it from `{doc_url}` if no id
   placeholder exists) and then fetch what it needs from the Paperless API itself. Trigger types: `2` Document
   Added, `3` Document Updated (see `WorkflowTriggerTypeEnum`). Rate limited.
   Endpoint `POST /api/v1/instances/{id}/paperless-workflow` creates/updates (idempotent, identified by its
   own webhook URL; name "Paperdeck Push (self-hosted)") such a workflow on the Paperless server via `/api/workflows/` using the instance token –
   only change URL/headers of an existing one, keep user modifications.
2. **Polling** per instance (configurable interval, jittered, backoff when unreachable, uses `If-None-Match`/
   small pages): `GET /api/documents/?ordering=-id&id__gt=<last>&fields=id,tags,correspondent,document_type,
   storage_path,modified,added` for new docs; `modified__gt=<watermark>` for changes (compare with
   `doc_snapshots` to derive tag added/removed); `/api/tasks/` (status FAILURE, not acknowledged) for failed
   consumption; `/api/trash/` diff for deletions (only ids); `/api/status/` or `/api/` for reachability
   (emit `server_unreachable` after N consecutive failures and `server_reachable` on recovery).
   Verify every query parameter in `docs/research/paperless-ngx-3.6.2-openapi.json`.
3. **Scheduler** for reminders: query Paperless with `custom_field_query` (verify syntax in the docs) for date
   fields in a window – never mirror documents.
4. **App update check**: GitHub Releases API for `PAPERDECK_UPDATE_REPO` (token optional), event `app_update`.
5. Internal errors → event `push_server_error` to admins (rate limited).

Event types (string enum, shared with the app): `document_added`, `document_inbox`, `document_processed`,
`document_failed`, `document_updated`, `document_deleted`, `tag_added`, `tag_removed`, `invoice_due`,
`invoice_overdue`, `contract_expiring`, `notice_period`, `reminder`, `inbox_stale`, `server_unreachable`,
`server_reachable`, `app_update`, `push_server_error`, `test`.

## Delivery
- Payload (JSON, ≤ 2 KB): `{"v":1,"id":"<event uuid>","type":"document_added","instance":"<instance uuid>",
  "doc":123,"prio":"high","ts":"…","rule":"<rule id>"}` – **no titles/contents by default**. Optional per device
  "include title" opt-in (privacy level `full`), then add `"title"`.
- APNs and FCM use operator credentials only (environment variables in `.env.example`). Advertise configured
  transports in status and reject unavailable registrations. Send APNs localized alerts with custom ids over HTTP/2
  and FCM HTTP v1 high-priority data messages. See [API](push-server-api.md) for privacy and retry behavior.
- UnifiedPush: device registers `endpoint`, `p256dh`, `auth` (from UnifiedPush connector 3 `PushEndpoint.pubKeySet`)
  → WebPush encrypted POST (pywebpush), handle 404/410 → mark device endpoint gone, 429/5xx → retry.
  Expose the server VAPID public key at `GET /api/v1/vapid` (generated once, stored encrypted) so the app can pass
  it to the connector.
- ntfy: publish JSON to `<server>/<topic>` with optional Bearer token, `Click: paperdeck://document/<id>?instance=…`,
  priority mapping, tags. This mode is for users who just use the ntfy app.
- Dedup via `events.dedup_key` (e.g. `doc_added:<instance>:<doc>`), per-device quiet hours (hold non-urgent until
  quiet hours end), retries with backoff, max attempts.

## REST API for the app (`/api/v1`, Bearer token)
Must exist and be documented in `docs/dev/push-server-api.md` + exported `docs/dev/push-server-openapi.json`:
`GET /status` (version, instances reachability), `GET /me`, `GET/POST/PATCH/DELETE /instances[/id]`,
`POST /instances/{id}/test`, `POST /instances/{id}/paperless-workflow`, `GET /vapid`,
`GET/POST/PATCH/DELETE /devices[/id]`, `POST /devices/{id}/test`, `GET/POST/PATCH/DELETE /rules[/id]`,
`GET/POST/PATCH/DELETE /reminders[/id]`, `GET /events?device=&unread=&cursor=` (history),
`POST /events/{id}/read`, `POST /events/read-all`, `GET /tokens`, `POST /tokens`, `DELETE /tokens/{id}`.
Pairing: admin UI shows a QR code containing `paperdeck://push-pair?url=<public url>&token=<new api token>`.

## Admin web UI (`/`, session cookie + CSRF token, login rate limited)
Pages: login, overview/system status (loop health, instances, devices, last events, version), instances
(add/edit/test/create workflow, show webhook URL + secret once), push settings (default ntfy server, VAPID key),
devices (list/remove/test), rules editor (AND/OR conditions, uses tag/correspondent/type names fetched live from
Paperless), reminders, test notification, event history, error log, users & API tokens (QR pairing),
settings export/import (JSON; secrets excluded unless an export passphrase is given → encrypted blob).
Dark mode (prefers-color-scheme + toggle), responsive/mobile, German + English (Accept-Language + user setting).
Clean, modern, no external CDN (all CSS/JS local).

## Operations
- `GET /healthz` (liveness) and `GET /readyz` (DB reachable AND every started background loop alive → else 503).
  Background loops must catch everything (including errors while recording errors) so a DB outage never kills them.
- Structured JSON logs, request id, no secrets.
- Rate limiting (in-memory token bucket) on login, webhook, token endpoints.
- CLI `python -m app.cli`: `backup <file>` (SQLite online backup API / pg_dump hint for PG), `restore <file>`,
  `create-user`, `reset-password`, `rotate-webhook-secret`.
- `push-server/Dockerfile`: multi-stage, `python:3.13-slim`, non-root uid 10001, `/data` volume, port 8080,
  `HEALTHCHECK` with python urllib against `/healthz`, OCI labels, runs `alembic upgrade head` on start.
- `.dockerignore`.

## Tests (must run green locally: `uv run --extra dev pytest -q`)
API, auth (tokens, sessions, CSRF), webhook auth + dedup, polling diff logic (respx-mocked Paperless responses that
match the OpenAPI schema), rule evaluation (AND/OR, tags, custom fields), reminders scheduling, delivery
(UnifiedPush encryption round-trip with a generated key pair, ntfy publish, retry/backoff, 410 handling),
quiet hours, DB migrations (alembic upgrade on empty SQLite), healthchecks (readyz 503 when a loop died),
security (no secrets in logs/export, rejected bad secrets), backup/restore CLI.
Integration tests against a real Paperless-ngx are marked `@pytest.mark.paperless` and only run when
`PAPERLESS_TEST_URL` + `PAPERLESS_TEST_TOKEN` are set (CI starts a throwaway Paperless-ngx container).
