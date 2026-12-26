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
- Additional codes: `409 instance_full | instance_limit | reminder_limit | token_gone`, `403 integrity_failed |
  blocked`, `503 integrity_unavailable`. Unknown request fields are rejected (`422`).
- Further limits: 120 authenticated calls/min and 5 test pushes/min per installation, 20 instance creations/h per
  installation, 20 challenges and 20 registrations/h per client IP; other request bodies ≤ 16 KB.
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
The app must use a Play Integrity **classic** request (`IntegrityManager.requestIntegrityToken`) with the
server-issued `nonce` as its nonce; standard requests have no nonce and are rejected. The server decodes the token
via `POST https://playintegrity.googleapis.com/v1/<pkg>:decodeIntegrityToken` and requires
`requestDetails.requestPackageName == HP_INTEGRITY_PACKAGE` (also `appIntegrity.packageName` if present),
`requestDetails.nonce == nonce`, `appIntegrity.appRecognitionVerdict == PLAY_RECOGNIZED` and
`deviceIntegrity.deviceRecognitionVerdict` containing `MEETS_DEVICE_INTEGRITY`. A nonce is consumed by the first
registration attempt, successful or not. `HP_INTEGRITY_MODE=off` (dev/CI only) skips the check (the nonce is still
required); the server logs a warning at start.
→ `201 {"installation_id": "<uuid>", "installation_secret": "<base64url, 32 bytes>"}` (secret shown once).
Failure → `403 {"detail": "integrity_failed"}`; Google unreachable or failing →
`503 {"detail": "integrity_unavailable"}` + `Retry-After` (retry with a new nonce).

### `PATCH /v1/installations/me` (auth)
`{"fcm_token"?: "...", "locale"?: "de"}` → `200 InstallationOut` (`id`, `platform`, `locale`, `created_at`,
`last_seen_at`, `instance_count`). Clears the `gone` flag when a new token is sent.

### `GET /v1/installations/me` (auth) → `200 InstallationOut`
### `DELETE /v1/installations/me` (auth) → `204`; deletes subscriptions and reminders.

## Instances

An *instance* is one Paperless-ngx server, identified only by a random id. Creating or joining makes the
installation a **member**; `PUT …/subscription` turns the membership into a subscription. Only members can use the
instance endpoints: unknown and foreign instances both give `404`, blocked instances `403 blocked` (removing the
own subscription still works).

### `POST /v1/instances` (auth)
`{}` → `201 {"instance_id": "<uuid>", "webhook_secret": "<base64url, 32 bytes>", "webhook_url": "https://<public>/v1/hooks/<instance_id>"}`.
The creator is a member immediately and receives pushes once it calls `PUT …/subscription`. Membership counts
against the 10-instances limit (`409 instance_limit`).

### `POST /v1/instances/{instance_id}/join` (auth)
`{"webhook_secret": "..."}` – used by further devices/users of the same Paperless; the app reads the secret from the
existing workflow whose webhook URL starts with the relay's base URL + `/v1/hooks/` (usually named
"Paperdeck Push"; needs workflow view permission). → `200 {"instance_id": "..."}`; wrong secret
`401`; limit `409 {"detail": "instance_full"}`.

### `POST /v1/instances/{instance_id}/rotate-secret` (auth, member)
→ `200 {"webhook_secret": "..."}`; old secret invalid immediately. App then updates the workflow header.
Rotation does not remove existing members. To lock out a device that joined with a leaked secret, create a new
instance and point the workflow at it.

### `PUT /v1/instances/{instance_id}/subscription` (auth)
```json
{"username": "daniel", "enabled": true, "quiet_hours": {"start": "22:00", "end": "07:00", "tz": "Europe/Vienna"} }
```
`quiet_hours` optional/null. → `200 {"instance_id": "...", "enabled": true, "quiet_hours": ...}`. Username is hashed
(`HMAC-SHA256(instance_salt, username.casefold())`) and discarded.

### `DELETE /v1/instances/{instance_id}/subscription` (auth) → `204`
Removes this installation's membership, subscription and reminders for the instance (re-joining needs the secret);
an instance without members is deleted after 7 days.

### `POST /v1/instances/{instance_id}/test` (auth) → `202`; sends a `test` push to this installation only
(`409 token_gone` if FCM rejected its token; send a new one with `PATCH` first).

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
`fire_at` updated, already fired keys kept as fired (until the retention purge). `key` ≤ 120 chars
`[A-Za-z0-9:._-]`, unique within the request, `doc_id` optional, `fire_at` with time zone. At most 1000 entries per
request. → `200 {"pending": 12}`; more than 200 pending → `409 reminder_limit` and nothing changes.
A `fire_at` more than 5 min in the past never creates a reminder and never replaces the time of a pending one (the
pending one is kept).

### `GET /v1/instances/{instance_id}/reminders` (auth) → `200 {"reminders": [{"key","fire_at","doc_id","fired_at"}]}`

Scheduler: every 30 s fires due reminders; quiet hours postpone to the window end. Quiet hours apply to
reminders only; `document_added` and `test` pushes are sent immediately. Reminders of a disabled subscription, or
overdue by more than 24 h (service outage, dead token), are marked fired without being sent. If FCM keeps failing,
a reminder is retried every 5 min (6 attempts). Delivery is at-least-once.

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

The app must make at least one authenticated call every 90 days (e.g. `GET /v1/installations/me` on start) even if
it only receives pushes; otherwise the installation is deleted.

Installation unseen for 90 days or `gone` for 30 days → deleted with subscriptions/reminders. Events 7 days.
Fired reminders 7 days. `last_seen_at` updates on any authenticated call (throttled to once per hour).

## Operational

`GET /healthz` (liveness), `GET /readyz` (DB check). No admin web UI; admin CLI `python -m hosted_push.cli`
(`stats`, `block-instance <id>`, `unblock-instance <id>`, `delete-installation <id>`, `purge`). Optional
`/metrics` (Prometheus) only when `HP_METRICS_TOKEN` is set, protected by bearer token.
