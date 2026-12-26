# Paperdeck Hosted Push

Central, operator-run push relay for store builds of Paperdeck. Paperless-ngx calls a webhook with a document id
and the owner's user name; the service hashes the name, finds the subscribed devices and sends an FCM data
message. It never learns the Paperless address, credentials or document contents.
(The self-hosted [`push-server/`](../push-server) is a separate, unaffected option.)

- API contract: [`docs/dev/hosted-push-api.md`](../docs/dev/hosted-push-api.md)
- Architecture, data model, threat model: [`docs/dev/hosted-push-spec.md`](../docs/dev/hosted-push-spec.md)
- Deployment and operation (German): [`deploy/README.md`](deploy/README.md)

## Development
```sh
uv run --extra dev pytest -q
uv run --extra dev ruff check .
uv export --no-dev --no-hashes --no-emit-project -o requirements.txt   # after changing dependencies
```
After changing the API, regenerate the OpenAPI file (a test compares it):
```sh
uv run python -m hosted_push.openapi > ../docs/dev/hosted-push-openapi.json
```

## Run locally
Needs a Google service account file even locally (it is parsed at start).
```sh
export HP_DATA_DIR=./data HP_PUBLIC_URL=http://localhost:8080 HP_INTEGRITY_MODE=off
export HP_ENC_KEY=$(openssl rand -base64 32) HP_FCM_SERVICE_ACCOUNT_FILE=/path/to/service-account.json
uv run python -m hosted_push.cli migrate
uv run uvicorn hosted_push.main:create_app --factory --port 8080 --no-access-log
```
Exactly **one** worker process is supported: rate limits, webhook fan-out and the reminder/retention loops live
in process memory.

## Configuration
| Variable | Default | Meaning |
|---|---|---|
| `HP_PUBLIC_URL` | required | public base URL (https; http only for localhost) |
| `HP_ENC_KEY` | required | 32 bytes, base64; encrypts FCM tokens |
| `HP_FCM_SERVICE_ACCOUNT_FILE` | required | Google service account for FCM |
| `HP_DATA_DIR` | `/data` | directory of `hosted-push.sqlite3` |
| `HP_INTEGRITY_MODE` | `play` | `off` skips verification (development/CI only) |
| `HP_INTEGRITY_PACKAGE` | `at.daschmidt.paperdeck` | expected Android package |
| `HP_INTEGRITY_SERVICE_ACCOUNT_FILE` | FCM file | service account for Play Integrity |
| `HP_TRUSTED_PROXIES` | empty | IPs/CIDRs whose `X-Forwarded-For` is trusted |
| `HP_METRICS_TOKEN` | unset | enables `/metrics` with this bearer token |
| `HP_ENABLE_DOCS` | `0` | serves `/docs` and `/openapi.json` |
| `HP_LOG_LEVEL` | `INFO` | log level |
| `HP_MAX_INSTALLATIONS_PER_INSTANCE` | `15` | |
| `HP_MAX_INSTANCES_PER_INSTALLATION` | `10` | |
| `HP_MAX_PENDING_REMINDERS` | `200` | per installation and instance |
| `HP_WEBHOOK_RATE_PER_MINUTE` | `60` | per instance, authenticated calls |
| `HP_WEBHOOK_MAX_BODY` / `HP_REMINDERS_MAX_BODY` / `HP_MAX_BODY` | `4096` / `65536` / `16384` | bytes |
| `HP_AUTH_FAILURES_PER_MINUTE` | `10` | per client IP |
| `HP_REGISTRATIONS_PER_HOUR` | `20` | per client IP, challenges and registrations each |
| `HP_INSTANCE_CREATES_PER_HOUR` | `20` | per installation |
| `HP_API_RATE_PER_MINUTE` | `120` | authenticated calls per installation |
| `HP_TEST_PUSHES_PER_MINUTE` | `5` | per installation |
| `HP_FCM_CONCURRENCY` | `20` | parallel FCM requests |
