# TODO / progress

Legend: ✅ done and verified (build/test actually ran) · 🟡 implemented, not yet verified on a device/server ·
⬜ open · ❌ not implemented (with reason)

## Phase 1 – Analysis
- ✅ Paperless-ngx API captured from a live 3.6.2 server (API v10): `docs/research/paperless-ngx-3.6.2-openapi.json`
- ✅ PaperNext public feature set researched: `docs/research/papernext-features.md`
- ✅ Architecture, compatibility matrix, security concept: `docs/dev/architecture.md`, `docs/dev/security.md`

## Phase 2 – Foundation
- ⬜ Gradle multi-module skeleton builds locally
- ⬜ GitHub repo + CI

## Phase 3+ – see sections below (filled while implementing)

## Push server (`push-server/`, `docker/`, `scripts/`)
- ✅ Core, REST API, admin UI, sync/webhook/reminders/delivery, CLI – `uv run --extra dev pytest -q` and `ruff check .` pass
- ✅ Alembic migration on empty SQLite (tested, incl. drift check against the models)
- 🟡 `Dockerfile`, compose files, `scripts/backup.sh` / `restore.sh`: written, `sh -n` checked, **never executed** (no Docker here)
- 🟡 ntfy `server.yml` and the `ntfy access` commands follow docs.ntfy.sh; not tried against a running ntfy server
- 🟡 Workflow placeholders `{{doc_id}}` / `{{doc_url}}` and `custom_field_query` syntax: used as implemented earlier; the
  Paperless docs site refused automated access (HTTP 403) when re-checking, so this is verified only against the OpenAPI schema
- ⬜ Integration tests marked `@pytest.mark.paperless` against a real Paperless-ngx (no such tests written yet)
- ⬜ CI workflow that builds/publishes `ghcr.io/daschmidt1994/papernext-push` (amd64 + arm64)
- ❌ Backup/restore of PostgreSQL via the CLI (documented `pg_dump`/`pg_restore` instead)
- ❌ App-side registration flow (Android app not part of this branch)
