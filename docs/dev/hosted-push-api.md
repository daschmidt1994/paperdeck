# Paperdeck Hosted Push – API contract (v1)

Central, operator-run push relay for store builds of Paperdeck. Binding contract between `hosted-push/` (server)
and the app (`app/lib/features/push/hosted_*`). The self-hosted `push-server/` is unaffected.

## Privacy principles (binding)

- The service never receives or stores: Paperless URL, Paperless tokens, document titles/content/files,
  correspondents, tags, reminder texts.
- It stores only: installation id + secret hash, FCM token (encrypted at rest), platform, locale, instance id +
  webhook-secret hash + server-side salt, `HMAC-SHA256(instance_salt, username)` per subscription, document ids in
  short-lived dedup events, reminder `(doc_id?, fire_at, key)` tuples.
- Plain usernames arrive only in webhooks and subscription calls; they are hashed immediately and never logged or
  persisted. Logs contain no tokens, secrets, usernames or full ids (8-char prefixes at most).

## Conventions

- Base path `/v1`, JSON (`application/json`), UTF-8, timestamps RFC 3339 UTC.
- Errors: `{"detail": "<code>"}`. `400` bad input, `401` auth, `403` integrity/blocked, `404`, `409` limit/conflict,
  `413` body too large, `422` validation, `429` rate limited (+ `Retry-After`).
- Device auth: `Authorization: Bearer <installation_id>.<installation_secret>`.
- Limits (env-configurable defaults): 15 installations per instance, 10 instances per installation, 200 pending
  reminders per installation and instance, webhook 60/min per instance, request body ≤ 4 KB (webhook) / 64 KB
  (reminder sync), failed auth 10/min per client IP.

## Installations

### `POST /v1/installations/challenge`
No auth. → `200 {"nonce": "<base64url, 32 bytes>", "expires_at": "..."}` (valid 5 min, single use).

### `POST /v1/installations`
```json
{"nonce": "...", "integrity_token": "<Play Integrity token or null>", "platform": "android",
 "fcm_token": "...", "locale": "de"}
```
Server verifies the Play Integrity token (standard request decoded via `playintegrity.googleapis.com/v1/<pkg>:decodeIntegrityToken`):
`requestDetails.requestPackageName == HP_INTEGRITY_PACKAGE`, `requestDetails.nonce == nonce`,
`appIntegrity.appRecognitionVerdict == PLAY_RECOGNIZED`, `deviceIntegrity.deviceRecognitionVerdict` contains
`MEETS_DEVICE_INTEGRITY`. `HP_INTEGRITY_MODE=off` (dev/CI only) skips the check; the server logs a warning at start.
→ `201 {"installation_id": "<uuid>", "installation_secret": "<base64url, 32 bytes>"}` (secret shown once).
Failure → `403 {"detail": "integrity_failed"}`.

### `PATCH /v1/installations/me` (auth)
`{"fcm_token"?: "...", "locale"?: "de"}` → `200 InstallationOut` (`id`, `platform`, `locale`, `created_at`,
`last_seen_at`, `instance_count`). Clears the `gone` flag when a new token is sent.

### `GET /v1/installations/me` (auth) → `200 InstallationOut`
### `DELETE /v1/installations/me` (auth) → `204`; deletes subscriptions and reminders.

## Instances

An *instance* is one Paperless-ngx server, identified only by a random id.

### `POST /v1/instances` (auth)
`{}` → `201 {"instance_id": "<uuid>", "webhook_secret": "<base64url, 32 bytes>", "webhook_url": "https://<public>/v1/hooks/<instance_id>"}`.
The creating installation is subscribed automatically once it calls `PUT …/subscription`.

### `POST /v1/instances/{instance_id}/join` (auth)
`{"webhook_secret": "..."}` – used by further devices/users of the same Paperless; the app reads the secret from the
existing "Paperdeck Push" workflow (needs workflow view permission). → `200 {"instance_id": "..."}`; wrong secret
`401`; limit `409 {"detail": "instance_full"}`.

### `POST /v1/instances/{instance_id}/rotate-secret` (auth, subscribed installation)
→ `200 {"webhook_secret": "..."}`; old secret invalid immediately. App then updates the workflow header.

### `PUT /v1/instances/{instance_id}/subscription` (auth)
```json
{"username": "daniel", "enabled": true, "quiet_hours": {"start": "22:00", "end": "07:00", "tz": "Europe/Vienna"} }
```
`quiet_hours` optional/null. → `200 {"instance_id": "...", "enabled": true, "quiet_hours": ...}`. Username is hashed
(`HMAC-SHA256(instance_salt, username.casefold())`) and discarded.

### `DELETE /v1/instances/{instance_id}/subscription` (auth) → `204`
Removes this installation's subscription and reminders for the instance; an instance without subscriptions is
deleted after 7 days.

### `POST /v1/instances/{instance_id}/test` (auth) → `202`; sends a `test` push to this installation only.

## Webhook (called by Paperless-ngx)

### `POST /v1/hooks/{instance_id}`
Header `X-Paperdeck-Secret: <webhook_secret>`. Paperless workflow action (type webhook) configured by the app:
`use_params: true`, `params: {"doc_id": "{{doc_id}}", "user": "{{owner_username}}"}`, `as_json: false`,
`include_document: false`, `headers: {"X-Paperdeck-Secret": "<secret>"}`, trigger "Document Added" (type 2).
The server accepts the fields as form data, JSON body or query parameters (in that order).
`doc_id` must be a positive integer; `user` may be empty (no owner).
→ `202`. Recipients: subscriptions whose user hash matches; empty `user` → all enabled subscriptions of the instance.
Dedup: `(instance_id, "document_added", doc_id)` within 24 h. Wrong/missing secret `401`; unknown instance `401`
(no existence oracle); disabled instance `403`.
Placeholders verified against paperless-ngx `src/documents/templating/workflows.py` (`doc_id`, `owner_username`).

## Reminders

Reminder rules and their texts live on the device. The app computes concrete occurrences (next 60 days) and syncs
them; the service only fires at the given time.

### `PUT /v1/instances/{instance_id}/reminders` (auth)
```json
{"reminders": [{"key": "r12:doc345:2027-01-31", "fire_at": "2027-01-24T07:00:00Z", "doc_id": 345}]}
```
Full desired set for this installation + instance (idempotent): new keys inserted, missing keys deleted, changed
`fire_at` updated, already fired keys kept as fired. `key` ≤ 120 chars `[A-Za-z0-9:._-]`, `doc_id` optional.
→ `200 {"pending": 12}`. Past `fire_at` (> 5 min ago) are ignored.

### `GET /v1/instances/{instance_id}/reminders` (auth) → `200 {"reminders": [{"key","fire_at","doc_id","fired_at"}]}`

Scheduler: every 30 s fires due reminders; quiet hours postpone to the window end.

## Push payload (FCM data-only, `android.priority = high`)

All values are strings:
```json
{"v": "1", "src": "hosted", "type": "document_added|reminder|test", "instance": "<instance_id>",
 "doc_id": "345", "key": "<reminder key, reminder only>", "event": "<event uuid>"}
```
The app maps `instance` to the local account, loads title/correspondent from its own Paperless and shows a local
notification; fallback text "New document" / localized. FCM `UNREGISTERED`/`NOT_FOUND`/token `INVALID_ARGUMENT` →
installation marked `gone` (no further sends until `PATCH` with a new token); 429/5xx → retry with backoff (max 3).

## Retention

Installation unseen for 90 days or `gone` for 30 days → deleted with subscriptions/reminders. Events 7 days.
Fired reminders 7 days. `last_seen_at` updates on any authenticated call (throttled to once per hour).

## Operational

`GET /healthz` (liveness), `GET /readyz` (DB check). No admin web UI; admin CLI `python -m hosted_push.cli`
(`stats`, `block-instance <id>`, `unblock-instance <id>`, `delete-installation <id>`, `purge`). Optional
`/metrics` (Prometheus) only when `HP_METRICS_TOKEN` is set, protected by bearer token.
