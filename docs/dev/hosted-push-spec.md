# Paperdeck Hosted Push – specification

Binding interface: [`hosted-push-api.md`](hosted-push-api.md) (machine readable:
[`hosted-push-openapi.json`](hosted-push-openapi.json)). Operation: `hosted-push/deploy/README.md`.

## Architecture

```
Paperless-ngx ──webhook (doc_id, owner name)──▶ Caddy ──▶ hosted-push ──FCM data message──▶ app
app ──register / subscribe / reminders────────▶ (TLS)     SQLite (WAL)                       │
app ◀───────────────── title, correspondent: fetched from the user's own Paperless ──────────┘
                                              hosted-push ──▶ Google (OAuth, FCM, Play Integrity)
```

One FastAPI process on SQLite. **Exactly one uvicorn worker**: rate limits, delivery tasks and the two loops
(reminders every 30 s, retention purge hourly) are in process memory. Handlers are `async` and do their database
work without yielding in between, so limit checks and deduplication cannot race. The only outbound hosts are
`oauth2.googleapis.com`, `fcm.googleapis.com` and `playintegrity.googleapis.com`; no user-supplied URL is ever
called.

| Module | Responsibility |
|---|---|
| `main`, `config`, `middleware` | app factory, `HP_*` validation, body limits, headers, last-resort error handler |
| `api/`, `hooks`, `schemas`, `deps` | endpoints, strict validation, authentication, rate limits |
| `delivery`, `fcm`, `google` | FCM HTTP v1 with retries and concurrency cap, service-account tokens |
| `integrity` | Play Integrity (classic request) |
| `scheduler`, `quiet` | reminders, quiet hours, retention |
| `crypto`, `db`, `models`, `migrations/` | AES-GCM, hashing, schema |
| `cli`, `stats` | operator commands, aggregate counts |

### Play Integrity: why the classic request
The service issues the nonce. Only *classic* requests carry it (`requestDetails.nonce`); *standard* requests carry
an app-chosen `requestHash` and rely on Google's replay protection. Registration happens once per installation, so
the classic request's higher latency and per-device throttle do not matter. Each nonce lives five minutes and is
deleted on first use. Google applies a daily decode quota (10,000 by default); request more before it gets close.

### Delivery semantics
- Webhook: authenticated, deduplicated for 24 h per `(instance, type, doc_id)`, answered `202`, sent afterwards.
  A crash or an FCM outage outlasting the retries loses that notification (the document itself is unaffected).
- Reminders: stored; marked fired after the send, so a crash in between repeats it (at-least-once).
- FCM: data-only, priority high, TTL 24 h; 429/5xx/network errors retried three times with backoff; dead tokens
  mark the installation `gone`.

## Data model

| Table | Columns | Removed |
|---|---|---|
| `challenges` | SHA-256(nonce), expiry | on use; after 5 min (next challenge or hourly purge) |
| `installations` | id, SHA-256(secret), FCM token (AES-256-GCM, bound to id), platform, locale, created, last seen, gone since | by the user; unseen 90 days; gone 30 days |
| `instances` | id, SHA-256(webhook secret), random 32-byte salt, created, last webhook, blocked, orphaned since | 7 days without members |
| `memberships` | installation, instance, HMAC-SHA256(salt, casefolded user name), enabled, quiet start/end/time zone, created | unsubscribe; with installation or instance |
| `reminders` | installation, instance, key, doc id, fire time, due time, attempts, fired time | by sync; 7 days after firing; with membership |
| `events` | event id, instance, type, doc id, time | 7 days |

SQLite runs with `foreign_keys` (cascades) and `secure_delete`. Deleted data persists in backups until they rotate.

Orphan detection runs in the hourly purge, so the 7 days count from the first purge without members (or from the
explicit unsubscribe).

## Threat model

Assets: FCM tokens, the link between people and devices, document-arrival metadata, availability, the Google
service-account key. Not held at all: Paperless address and credentials, titles, contents, reminder texts.

| # | Abuse case | Mitigation | Residual risk |
|---|---|---|---|
| 1 | Scripted fake registrations | Play Integrity (genuine app and device), single-use nonce, per-IP limits | attacker with many real devices and IPs |
| 2 | Flooding challenges / burning the Integrity quota | per-IP limits, nonce consumed before Google is asked, cap of 10,000 open challenges | a botnet can block *new* registrations for minutes |
| 3 | Guessing installation or webhook secrets | 256-bit random secrets, hashed, constant-time comparison, 10 failures/min per IP (IPv6 per /64) | none practical |
| 4 | Probing which instances exist | identical `401`/`404` for unknown and wrong; random UUIDs | – |
| 5 | Leaked webhook secret (anyone who may view workflows in that Paperless) | fake events only carry a document id, the app loads real data from Paperless; rate limit; rotation; new instance | until then the holder can join, subscribe under any user name and see document ids and arrival times |
| 6 | A member subscribes under another user's name | only holders of the secret can be members; the app can only load documents its Paperless account may see | the service cannot verify user names: ids and timing of others on the same Paperless are visible |
| 7 | Filling the 15 device slots of an instance | requires the secret; create a new instance | – |
| 8 | Exhausting another instance's webhook budget | only authenticated webhooks are counted | – |
| 9 | Oversized or slow requests | size limits before parsing (4/16/64 KB), Caddy read timeouts, bounded limiter memory, container memory limits | volumetric DDoS is out of scope |
| 10 | Stolen database or backup | secrets hashed, tokens encrypted with a key that is not in the database, no user names | user names are guessable: with the salts an attacker can test candidates against the HMACs |
| 11 | Compromised server | minimal data, non-root read-only container, no inbound admin interface | full: live webhooks reveal user names, the key decrypts tokens, the service-account key can send pushes |
| 12 | Secrets or personal data in logs | no access logs, Caddy error logs stripped of headers/URI/addresses, ids cut to 8 characters, validation errors never echo input, SQL parameters hidden, redaction filter; tests assert it | third-party library messages |
| 13 | Replayed integrity token or webhook | single-use nonce; TLS and 24 h dedup | a webhook repeated after 24 h notifies again |
| 14 | Spoofed `X-Forwarded-For` to evade IP limits | only honoured from `HP_TRUSTED_PROXIES`; Caddy discards client-supplied values | – |
| 15 | Google learns metadata | data-only messages with ids, type and reminder key | Google sees device token, timing and these ids |

Operator notes: an app chooses reminder `key`s, so it must not put names or texts in them.
