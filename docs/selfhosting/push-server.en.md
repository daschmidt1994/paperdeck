# Paperdeck push server – self-hosting guide

*Deutsch: [push-server.de.md](push-server.de.md)*

The push server is **optional**. The Paperdeck app works fully without it; the server only adds push notifications
(new documents, tag changes, failed imports, due invoices, reminders, Paperless unreachable …) while the app is closed.

What it does:

- watches one or more of your Paperless-ngx servers (polling, plus an optional Paperless workflow webhook),
- evaluates your rules and reminders,
- sends **privacy-preserving** push messages (ids and event type only, no titles or content unless you opt in per
  device) to your phone through APNs, FCM, **UnifiedPush** (end-to-end encrypted WebPush) or a plain **ntfy** topic.

It stores no copy of your documents, has no telemetry and makes no outbound requests except to your Paperless
servers, configured Apple/Google services, your push endpoints/ntfy server and – optionally – the GitHub releases API for the "new app version"
notification (`PAPERDECK_UPDATE_CHECK=false` turns that off).

## 1. How push reaches your phone

### Native push (optional)

Only the operator configures provider credentials. Set these environment variables on the push server and
restart it. Mount key files read-only at the configured container paths, readable by UID 10001.
Never put signing keys or service accounts in the app or a device request.

- **iOS** — Enable Push Notifications for the app identifier and provisioning profile. Set
  `PAPERDECK_APNS_KEY_FILE` (Apple .p8 file) or `PAPERDECK_APNS_KEY` (inline PEM), plus
  `PAPERDECK_APNS_KEY_ID`, `PAPERDECK_APNS_TEAM_ID` and `PAPERDECK_APNS_TOPIC` (bundle ID,
  default `at.daschmidt.paperdeck`). Development devices use sandbox, TestFlight and App Store use production.
- **Android** — Enable FCM HTTP v1 and set `PAPERDECK_FCM_SERVICE_ACCOUNT_FILE` or
  `PAPERDECK_FCM_SERVICE_ACCOUNT_JSON` to a service account with messaging permission. The JSON supplies
  the project ID. Build the Android app with a `--dart-define=NAME=value` for each of `FIREBASE_API_KEY`,
  `FIREBASE_APP_ID`, `FIREBASE_PROJECT_ID`, `FIREBASE_SENDER_ID` from that project's Android app.
  Without these values choose UnifiedPush. No google-services.json is needed.

Check **Push settings** for available transports. The server encrypts registration tokens at rest.
Apple or Google receives the selected payload, including document titles if you choose full privacy.
Hidden privacy omits document IDs and titles. Pair separately for each Paperless account. Creating an
instance from the app requires permission to share the Paperless API token with this server.

### UnifiedPush (Android)

```
Paperless-ngx ──(poll / webhook)──▶ Paperdeck push server ──(encrypted WebPush)──▶ push endpoint ──▶ distributor app ──▶ Paperdeck app
```

**UnifiedPush needs a distributor app on the phone**, for example the **ntfy** app (from F-Droid or Google Play)
or another UnifiedPush distributor. Install it first and select it in the Paperdeck app. Without a distributor the
UnifiedPush transport cannot work. If you only want to use the ntfy app directly, choose the plain **ntfy transport**
via the devices API (topic-based, not end-to-end encrypted beyond HTTPS).

The push endpoint is provided by the distributor's server: either the public `ntfy.sh` (or any public UnifiedPush
server) or your own ntfy server (section 8).

### Android limitations you should know

- **Force stop**: if you force-stop the app (*Settings > Apps > Paperdeck > Force stop*, or "close all" on some
  manufacturers' skins), Android blocks its receivers until you open it again. Pushes are not delivered meanwhile (the server retries with
  backoff for a limited number of attempts, then gives up on that notification; it stays in the history). Swiping the app away from
  recents is fine on stock Android; some vendors treat it like a force-stop.
- **Battery optimisation**: exclude both the distributor app (ntfy) and Paperdeck from battery optimisation
  (*Settings > Apps > … > Battery > Unrestricted*), otherwise Doze and vendor task killers delay or drop pushes.
  See <https://dontkillmyapp.com> for device specifics.
- The distributor app must itself keep a connection (or use FCM/other fallbacks it provides). With a self-hosted ntfy
  server and no Google services this is the persistent notification of the ntfy app: it is expected.

## 2. Requirements

- A host with Docker (Engine 24+ and the Compose plugin v2.24 or newer) – x86-64 or ARM64 (Raspberry Pi 4/5, Apple
  silicon VMs, Ampere …). The image is published for both.
- The server must reach your Paperless-ngx server (HTTP/HTTPS). For webhooks, Paperless must reach the push server too;
  polling alone needs only the first direction.
- Your phone must reach the push server (the app talks to it directly) – public HTTPS, VPN, or Tailscale.
- About 100 MB RAM. SQLite is the default database; PostgreSQL is optional.
- A Paperless-ngx API token for each instance (*Paperless > My Profile > API Auth Token*). A dedicated read-only user is
  recommended; creating the workflow from Paperdeck needs rights to edit workflows (otherwise create it manually, see 7).

## 3. Quick start (Docker Compose)

```sh
git clone https://github.com/daschmidt1994/paperdeck.git
cd paperdeck
cp .env.example .env
$EDITOR .env                # set at least PAPERDECK_PUBLIC_URL
docker compose up -d
docker compose logs push
```

- The first start creates the user `admin`. If `PAPERDECK_ADMIN_PASSWORD` is empty, a random password is written to
  `/data/initial-admin-password.txt` (the log only tells you the path):
  `docker compose exec push cat /data/initial-admin-password.txt`. Sign in, change the password, delete the file.
- Open `http://<host>:8080` (or your HTTPS address, section 6). The compose healthcheck uses `/readyz`.
- Database migrations run automatically on every container start.

`docker/compose.yml` is the same service for use with `-f`; `docker/compose-ntfy.yml` adds a self-hosted ntfy server
(section 8). Image: `ghcr.io/daschmidt1994/paperdeck-push` (tags `latest` and release versions as published by the project's CI). To build it yourself: `docker build -t paperdeck-push push-server`; then use that name in the compose file.

### Configuration

All settings are environment variables; `.env.example` documents each one. The important ones:

| Variable | Meaning |
| --- | --- |
| `PAPERDECK_PUBLIC_URL` | HTTPS address of the server as seen by the app and Paperless (webhook URL, pairing QR) |
| `PAPERDECK_ADMIN_USER` / `PAPERDECK_ADMIN_PASSWORD` | first admin account (random password if empty) |
| `PAPERDECK_SECRET_KEY` | encryption key for stored tokens (generated into `/data/secret.key` if empty) |
| `DATABASE_URL` | e.g. `postgresql+psycopg://user:pass@db:5432/paperdeck`; default SQLite in `/data` |
| `PAPERDECK_TRUSTED_PROXIES` | proxies whose `X-Forwarded-For` is trusted (rate limiting) |
| `PAPERDECK_NTFY_URL`, `PAPERDECK_NTFY_TOKEN` | default ntfy server for the ntfy transport |
| `PAPERDECK_DEFAULT_POLL_SECONDS` | poll interval for instances without their own (default 300) |
| `PAPERDECK_UPDATE_CHECK` | `false` disables the GitHub release check |

**Keep `/data` (database + `secret.key`) and your `PAPERDECK_SECRET_KEY` in your backups**: stored Paperless tokens are
encrypted with the key and cannot be recovered without it.

## 4. First steps in the web UI

1. **Instances > Add**: name, Paperless base URL (e.g. `https://paperless.example.com`), API token. Optional: extra
   HTTP headers (e.g. for an authenticating reverse proxy), a custom CA certificate, "verify TLS". *Test connection*
   shows the Paperless version and latency. The webhook secret is shown **once** after creating the instance.
2. **Users > App pairing** (`/tokens`): shows a QR code `paperdeck://push-pair?url=…&token=…`. Scan it in the Paperdeck
   app (push server settings) or paste URL and token. Tokens can be revoked at any time.
3. In the app, register the phone as a device (APNs, FCM or UnifiedPush). It appears under **Devices**; use *Test* to send a
   notification.
4. **Rules**: choose events (new document, inbox, tag added, failed import, …), conditions (tags any/all/none,
   correspondent, document type, storage path, custom fields; AND/OR groups) and priority. Every new instance gets a "Default" rule for the common document events. Names for tags, correspondents etc. are fetched live from Paperless.
5. **Reminders**: date custom fields (due in N days, overdue, contract ends, notice period), inbox documents older
   than N days, or custom one-off/recurring reminders.
6. **History**, **Error log**, **Push settings** (default ntfy server, VAPID key), **Export / import** (settings as
   JSON; secrets are only included, encrypted, when you give a passphrase).

## 5. Platform notes

### Portainer
See `docker/examples/portainer.md`: create a stack from the root `docker-compose.yml`, add the environment variables
in the stack form, deploy.

### Unraid
Copy `docker/examples/unraid-template.xml` to `/boot/config/plugins/dockerMan/templates-user/paperdeck-push.xml` and
add the container from *Docker > Add Container > Template*. Set the public URL; make the appdata folder writable for
uid 10001 (`chown -R 10001:10001 /mnt/user/appdata/paperdeck-push`). Put the container behind your reverse proxy
(Nginx Proxy Manager, SWAG, Traefik).

### Proxmox (LXC + Docker)
Create an unprivileged Debian 12/13 LXC (1 vCPU, 512 MB RAM, 4 GB disk). In the container options enable **nesting**
(and `keyctl` for Docker inside unprivileged LXC). Inside: install Docker from the official Docker apt repository
(<https://docs.docker.com/engine/install/debian/>), then follow the quick start. Make sure the LXC has a fixed IP or
DHCP reservation; back up the container with Proxmox Backup/vzdump *and* use `scripts/backup.sh` for a portable archive.

### Synology
See `docker/examples/synology.md` (Container Manager project + DSM reverse proxy).

### Raspberry Pi / ARM64
Use a 64-bit OS (Raspberry Pi OS 64-bit, Ubuntu Server). The published image contains an `arm64` variant, so the
quick start works unchanged. Keep `/data` on an SSD or a good SD card; SQLite writes are small.

## 6. Reverse proxy and HTTPS

Run the push server behind a TLS-terminating reverse proxy and use the HTTPS address as `PAPERDECK_PUBLIC_URL`. Set
`PAPERDECK_TRUSTED_PROXIES` to the proxy's address/subnet so login and webhook rate limits see the real client address.

- **Traefik**: `docker/examples/traefik.yml` (labels).
- **Caddy**: `docker/examples/Caddyfile` (automatic certificates).
- **Nginx Proxy Manager**: `docker/examples/nginx-proxy-manager.md`.
- **Tailscale**: `docker/examples/tailscale.yml` runs the server inside your tailnet with `tailscale serve` HTTPS. The
  phone needs the Tailscale app; Paperless webhooks only work if Paperless is on the tailnet as well. Polling works
  in every case as long as the push server can reach Paperless.

Do not expose the server over plain HTTP outside a trusted network: API tokens are bearer tokens.

## 7. Connecting Paperless-ngx

**Polling** works without any change in Paperless (default every 5 minutes per instance, adjustable). For immediate
notifications add a **webhook**:

- *Automatic*: *Instances > (your instance) > Create / update Paperless workflow*. Paperdeck creates (or only repoints) a
  workflow named **Paperdeck Push (self-hosted)** (recognised by its webhook URL; an older "Paperdeck Push" workflow with that URL is renamed) through the Paperless API: triggers *Document Added* and *Document Updated*, action
  *Webhook* to `<PUBLIC_URL>/api/v1/hooks/paperless/<instance id>`, header `X-Paperdeck-Secret`, parameters
  `doc_id={{doc_id}}` and `doc_url={{doc_url}}`, **without** attaching the document. Each run also generates a new webhook secret
  and writes it into the workflow; changes you made to the workflow in Paperless are preserved.
- *Manual*: *Paperless > Workflows > Add*: trigger Document Added (and a second one for Document Updated), action
  **Webhook**, URL and header as above, "Send parameters as JSON" on, include document **off**. The webhook only
  needs the document id; the server fetches anything else itself.
- Paperless must be able to reach the push server's URL. If Paperless refuses webhooks to private or internal addresses,
  look at the webhook-related settings in the Paperless-ngx configuration documentation (for example
  `PAPERLESS_WEBHOOKS_ALLOW_INTERNAL_REQUESTS`); polling still works.

## 8. ntfy: your own server or an existing one

**Existing server** (public `ntfy.sh`, or one you already run): install the ntfy app, set its default server if it is
self-hosted, and choose it as distributor in Paperdeck. Nothing to configure on the push server for UnifiedPush; for the
plain ntfy transport enter the server URL, topic and token per device (or set `PAPERDECK_NTFY_URL`/`PAPERDECK_NTFY_TOKEN`
as default). Public servers see only encrypted payloads when you use UnifiedPush; with the plain ntfy transport they see
the notification text, so use your own server for anything beyond testing.

**Your own server**: use `docker/compose-ntfy.yml`:

```sh
# 1. edit docker/ntfy/server.yml: set base-url to the public HTTPS address of ntfy
docker compose -f docker/compose-ntfy.yml --env-file .env up -d
# 2. one-time access setup (server.yml uses auth-default-access: deny-all)
docker compose -f docker/compose-ntfy.yml exec ntfy ntfy access '*' 'up*' write-only
docker compose -f docker/compose-ntfy.yml exec ntfy ntfy user add phone
docker compose -f docker/compose-ntfy.yml exec ntfy ntfy access phone 'up*' read-only
```

Expose ntfy through your reverse proxy (WebSockets and long-lived connections must be allowed; examples in
`docker/examples/`). In the ntfy Android app set the default server to your address, add the user `phone`
(*Settings > Manage users*), and select ntfy as the UnifiedPush distributor in Android/Paperdeck.

`up*` is the topic prefix the ntfy docs reserve for UnifiedPush; with `deny-all` anonymous clients may only publish
to such topics (that is how the push server delivers to your endpoint) while subscribing requires the login. The
settings in `docker/ntfy/server.yml` follow <https://docs.ntfy.sh/config/> (`base-url`, `behind-proxy`, `cache-file`,
`auth-file`, `auth-default-access`).

## 9. Backup, restore, update

**Backup** (SQLite): `scripts/backup.sh [-d DIR] [-k KEEP] [-f COMPOSE_FILE]` writes
`paperdeck-<UTC timestamp>.tar.gz` (consistent online SQLite backup + `secret.key` + checksums), checks it, and keeps the
newest `KEEP` (default 14). Schedule it with cron, e.g. `15 3 * * * cd /opt/paperdeck && scripts/backup.sh`.
The archive contains the encryption key – store it as privately as the database. Manual equivalent:
`docker compose exec -T push python -m app.cli backup - > backup.tar.gz`.

**Restore**: `scripts/restore.sh [-f COMPOSE_FILE] backup.tar.gz` verifies the archive, stops the service, restores
database and key (the old database stays as `paperdeck.db.pre-restore-<timestamp>`), and starts it again. If you
manage the key with `PAPERDECK_SECRET_KEY`, the same value must be set on the new host.

**PostgreSQL**: use `pg_dump --format=custom` / `pg_restore --clean --if-exists` for the database and back up the
secret key separately; `app.cli backup` refuses to work on PostgreSQL and says so.

**Update**: `docker compose pull && docker compose up -d`. Migrations run at start. Back up first for major
versions. Pin a version tag via `PAPERDECK_IMAGE_TAG` if you do not want `latest`.

**CLI**: `docker compose exec push python -m app.cli create-user NAME [--admin]`, `reset-password NAME`,
`rotate-webhook-secret INSTANCE`, `migrate`. Password prompts are interactive; `--password-stdin` reads from stdin
(then use `exec -T`).

## 10. Troubleshooting

| Symptom | Check |
| --- | --- |
| Container "unhealthy" | `docker compose logs push`; `/readyz` lists the problem (database, or a dead background loop) |
| Cannot sign in | Password from `/data/initial-admin-password.txt`; reset with `python -m app.cli reset-password admin`; too many attempts are rate limited for a few minutes |
| Instance test fails | URL reachable from the **container** (not just your browser)? Token valid? Self-signed certificate: add the CA PEM or disable TLS verification for that instance. The server talks to the Paperless-ngx REST API version 10 (developed against Paperless-ngx 3.6.2); the test result shows the detected version. |
| No notifications at all | Device *Test* button. *Devices* shows `endpoint gone` after HTTP 404/410 from the push service: re-register in the app. Error log page shows delivery failures. Distributor app installed, not battery-restricted, app not force-stopped (section 1)? |
| Notifications late | Polling interval; set up the webhook (section 7); quiet hours on the device; battery optimisation |
| Webhook never arrives | Paperless **Workflow** enabled? Paperless server can reach the URL (DNS, firewall, its webhook host allow-list)? Wrong secret answers HTTP 401, flood answers 429. *Instances* shows the time of the last webhook. |
| Lost `secret.key` | Stored Paperless/ntfy tokens cannot be decrypted; re-enter them in the UI (users, rules and history survive). |
| Behind proxy: everybody rate limited together | Set `PAPERDECK_TRUSTED_PROXIES` to the proxy network |
| Logs | JSON by default (`PAPERDECK_LOG_JSON=false` for text). Tokens, passwords and Authorization headers are redacted. Set `PAPERDECK_LOG_LEVEL=DEBUG` temporarily if needed. |

## 11. Security notes

- Use HTTPS; treat API tokens like passwords (revoke in *App pairing*).
- Paperless tokens, ntfy tokens, push keys and extra headers are encrypted in the database with `PAPERDECK_SECRET_KEY`.
- Webhook secrets are stored hashed, compared in constant time, and can be rotated at any time.
- Push payloads contain ids and an event type only. Enabling the `full` privacy level adds document titles to the
  message that goes through your push service: do that only with your own ntfy server or UnifiedPush encryption.
- The container runs as non-root (uid 10001) with a read-only root filesystem in the provided compose files.
