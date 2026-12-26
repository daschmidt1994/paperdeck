# Paperdeck push server – REST API

The API used by the Android and iOS apps (and usable by any script). The machine-readable schema is
[`push-server-openapi.json`](push-server-openapi.json), exported from the application with
`cd push-server && uv run python ../scripts/export-openapi.py`; a test fails if the file is out of date. A running server
serves the same schema at `/api/v1/openapi.json` (the Swagger UI is disabled because it would load assets from a CDN).

Base path: `/api/v1`. All bodies are JSON (`Content-Type: application/json`), timestamps are ISO 8601 in UTC.

## Authentication

`Authorization: Bearer <api token>` on every endpoint except the webhook. Tokens are created

- in the admin web UI (*Users & tokens*, also as a pairing QR code `paperdeck://push-pair?url=<public url>&token=<token>`), or
- with `POST /api/v1/tokens` using an existing token.

Tokens are shown once; the server only stores a SHA-256 hash and a display prefix. Failed authentication is rate
limited per client address (`429` + `Retry-After`). Every resource belongs to the token's user; other users' resources
answer `404`.

Errors use FastAPI's shape: `{"detail": "message"}` (or a list of validation errors for `422`). Status codes: `401`
bad/missing token, `404` unknown id, `409` conflicts (e.g. duplicate names), `422` validation, `429` rate limited.

## Endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| GET | `/status` | server version, time, per-instance reachability, device count, background loop health, available `transports` |
| GET | `/me` | current user (`id`, `username`, `is_admin`, `locale`) |
| GET, POST | `/instances` | list / add a Paperless-ngx instance (`name`, `base_url`, `token`, optional `headers`, `ca_pem`, `verify_tls`, `poll_interval`, `enabled`). The create response contains the one-time `webhook_secret`. |
| GET, PATCH, DELETE | `/instances/{id}` | read / change / remove. The Paperless token and header *values* are never returned (`header_names`, `has_ca` only). |
| POST | `/instances/{id}/test` | contacts Paperless (`/api/` + document count): `ok`, `version`, `api_version`, `document_count`, `latency_ms`, `error` |
| POST | `/instances/{id}/rotate-webhook-secret` | new webhook secret (shown once); the old one stops working immediately |
| POST | `/instances/{id}/paperless-workflow` | create or update the "Paperdeck Push (self-hosted)" workflow in Paperless via `/api/workflows/` (idempotent; the workflow is identified by this server's webhook URL of the instance, and only URL/headers of an existing one are touched; a legacy "Paperdeck Push" workflow with that URL is adopted and renamed). Body `{"rotate_secret": bool, "webhook_secret": str?}`. |
| GET | `/vapid` | `{"public_key": "<base64url>"}`: the server's VAPID public key (application server key for the UnifiedPush connector) |
| GET, POST | `/devices` | list / register a device (see below) |
| GET, PATCH, DELETE | `/devices/{id}` | read / change / remove (PATCH the existing device with fresh subscription keys or token to clear `endpoint_gone`) |
| POST | `/devices/{id}/test` | sends a `test` event to this device and reports `status` / `error` |
| GET, POST | `/rules` | notification rules |
| GET, PATCH, DELETE | `/rules/{id}` | |
| GET, POST | `/reminders` | reminders |
| GET, PATCH, DELETE | `/reminders/{id}` | |
| GET | `/events?device=&unread=&cursor=&limit=` | delivery history of your devices, newest first, cursor pagination (`next_cursor` is `null` on the last page; `limit` 1–200, default 50) |
| POST | `/events/{event_id}/read` | mark an event read (optional `?device=`) |
| POST | `/events/read-all` | mark everything read; body `{"device": "<id>"}` optional |
| GET, POST | `/tokens` | list / create API tokens (`{"name": "..."}`; the token is in the response once) |
| DELETE | `/tokens/{id}` | revoke |
| POST | `/hooks/paperless/{instance_id}` | **webhook**, see below (no Bearer token; header `X-Paperdeck-Secret`) |

Operational endpoints without auth: `GET /healthz` (liveness) and `GET /readyz` (`503` when the database is down or a
background loop has died, body lists the problems).

## Devices

```json
{
  "name": "Pixel 9",
  "transport": "unifiedpush",
  "endpoint": "https://ntfy.example.com/upAbCdEf123",
  "p256dh": "<pubKeySet.pubKey, base64url>",
  "auth": "<pubKeySet.auth, base64url>",
  "instance_ids": [],
  "privacy": "minimal",
  "quiet_start": "22:00", "quiet_end": "07:00", "quiet_tz": "Europe/Vienna"
}
```

- `transport`: `unifiedpush` (needs `endpoint`, `p256dh`, `auth` from the UnifiedPush connector) or `ntfy`
  (needs `ntfy_topic`; `ntfy_server` falls back to the server-wide default; optional write-only `ntfy_token`)
  or `apns` (Apple Push Notification service, needs `apns_token` device token in hex + optional `apns_environment`)
  or `fcm` (Firebase Cloud Messaging, needs `fcm_token` = FCM registration token).
- `instance_ids`: empty = all of the user's instances.
- `privacy`: `hidden` (generic text, no document reference), `minimal` (type + ids, localised generic text; default),
  `full` (additionally the document title, fetched from Paperless just before sending).
- Quiet hours (`HH:MM`, time zone `quiet_tz`): non-urgent notifications are held until the quiet period ends. Rules with
  `bypass_quiet_hours` and `urgent` priority are delivered immediately.
- Secrets (`p256dh`, `auth`, `ntfy_token`, `apns_token`, `fcm_token`) are stored encrypted and never returned; the output shows
  `endpoint_host`, `has_ntfy_token`, `endpoint_gone`, `last_success_at`, `failure_count`.

Native transports require operator configuration via environment variables only (see
[setup](../selfhosting/push-server.en.md)). Unavailable transports, unknown fields and mismatched transport
credentials return 422. APNs defaults to `production`, with `sandbox` for development provisioning.
Use `platform: "ios"` for APNs. Supply only the subscription fields for the chosen transport.
Each registration creates a device. Save its id for PATCH and DELETE.

## Push payload

UnifiedPush messages are WebPush-encrypted (RFC 8291 `aes128gcm`, VAPID-signed) JSON of at most 2 KB:

```json
{"v":1,"id":"<event uuid>","type":"document_added","instance":"<instance uuid>","doc":123,
 "prio":"high","ts":"2026-12-19T10:00:00Z","rule":"<rule uuid>"}
```

Further optional keys: `title` (only `privacy: full`), `tag` (changed tag id for `tag_added`/`tag_removed`),
`reminder`, `release`, `component`. By default the payload carries **no titles or content**. The app resolves the
document itself via the Paperless API.

FCM HTTP v1 delivers these same fields as strings in `message.data` with high Android priority and a
one-day TTL. APNs sends the fields at the top level next to `aps`, with a localized alert in the push user's
language. A full-privacy title appears only in the APNs alert. Hidden messages carry just `v`, `id`,
`ts` and `type: "hidden"` on all three transports.

The `ntfy` transport publishes JSON to the ntfy server (`topic`, `title`, `message`, `priority` 2–5, `tags`, and
`click: paperdeck://document/<id>?instance=<uuid>` unless `privacy` is `hidden`) with an optional
`Authorization: Bearer` token.

Delivery: UnifiedPush 404/410, APNs 410/BadDeviceToken/Unregistered and FCM UNREGISTERED/NOT_FOUND or token-specific INVALID_ARGUMENT mark the endpoint as gone (the device must re-register);
`429`/`5xx`/network errors are retried with exponential backoff (30 s doubling, max 6 h, honouring `Retry-After`) up
to `max_delivery_attempts` (8).

### Event types

`document_added`, `document_inbox`, `document_processed`, `document_failed`, `document_updated`, `document_deleted`,
`tag_added`, `tag_removed`, `invoice_due`, `invoice_overdue`, `contract_expiring`, `notice_period`, `reminder`,
`inbox_stale`, `server_unreachable`, `server_reachable`, `app_update`, `push_server_error`, `test`.

Rules can select `document_*`, `tag_*` and `server_*` types; the remaining types are produced by reminders and by
the server itself.

A new document produces one event: `document_inbox` if it already has an inbox tag, otherwise `document_added`.
A rule subscribing to either type matches a new inbox document.

## Rules

```json
{
  "name": "Invoices",
  "instance_id": null,
  "event_types": ["document_added", "tag_added"],
  "priority": "high",
  "bypass_quiet_hours": false,
  "conditions": {
    "kind": "group", "op": "and",
    "children": [
      {"kind": "tags", "mode": "any", "ids": [7]},
      {"kind": "group", "op": "or", "children": [
        {"kind": "correspondent", "ids": [3, 4]},
        {"kind": "custom_field", "field_id": 4, "operator": "exists"}
      ]}
    ]
  }
}
```

Condition nodes: `group` (`op` `and`/`or`), `tags` (`mode` `any`/`all`/`none`, `ids`), `correspondent` /
`document_type` / `storage_path` (`ids`, optional `negate`), `changed_tag` (`ids`, for `tag_added`/`tag_removed`),
`custom_field` (`field_id`, `operator` `eq|ne|gt|gte|lt|lte|contains|exists|not_exists`, `value`).
`conditions: null` matches everything. Ids are Paperless-ngx object ids of the rule's instance.
`instance_id: null` applies the rule to all of the user's instances.

## Reminders

`kind` and `config`:

- `custom_field_date`: `field_id` (a Paperless **date** custom field), `offset_days` (0–3650),
  `direction` `before` (documents whose date is within the next N days, default event `invoice_due`) or `after`
  (date is N or more days in the past, default event `invoice_overdue`), `event_type` (`invoice_due`,
  `invoice_overdue`, `contract_expiring`, `notice_period`, `reminder`), `time` (local `HH:MM`, default `08:00`),
  `tz`, `lookback_days` (default 365, only for `after`).
- `inbox_age`: `days` (1–3650): documents in the inbox for longer than that (`inbox_stale`), `time`, `tz`.
- `custom`: exactly one of `at` (local ISO date-time, must be in the future) or `recurrence`
  (`freq` `daily|weekly|monthly|yearly`, `time`, plus `weekday` 0–6 / `day` 1–31 / `month` 1–12 as needed),
  optional `doc_id`, `tz`. Event type `reminder`.

`repeat_hours` re-notifies about still-open items every N hours; without it every document/date combination is
notified once. `conditions` use the same tree as rules. Documents are queried live from Paperless on each run
(`custom_field_query`, `is_in_inbox`, `added__lt`); nothing is mirrored. Responses include `next_run_at`,
`last_fired_at` and `last_error`.

## Webhook

`POST /api/v1/hooks/paperless/{instance_id}`, header `X-Paperdeck-Secret: <instance webhook secret>`, answered `202`.
Sent by a Paperless-ngx workflow action of type *Webhook* (trigger *Document Added* / *Document Updated*) with
parameters `doc_id={{doc_id}}` and `doc_url={{doc_url}}` (JSON or form encoded). Only the document id is used (taken from
`doc_id`, or parsed from `doc_url`); the server then asks Paperless for what it needs. `include_document` is never
enabled. Wrong or missing secret: `401`; rate limited per client and instance: `429`; bodies over 16 KB: `413`.
The endpoint `POST /instances/{id}/paperless-workflow` creates this workflow for you.

## Pairing and polling-only operation

Webhooks are optional: every instance is also polled (`poll_interval`, default 300 s) for new and changed documents,
failed consumption tasks, deletions (trash) and reachability, so the server works when Paperless cannot reach it.
