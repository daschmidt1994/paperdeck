# Paperdeck – rules for every contributor (human or agent)

Paperdeck is an independent, self-hosted Android client for an existing **Paperless-ngx** server plus an
optional self-hosted push server. Repository name: `PaperNext-Selfhosted`, owner `daschmidt1994`.
App name **Paperdeck**, applicationId `at.daschmidt.paperdeck`. License GPL-3.0-only.

## Non-negotiable
- **No invented API endpoints.** The authoritative Paperless-ngx contract is
  `docs/research/paperless-ngx-3.6.2-openapi.json` (Paperless-ngx 3.6.2, API version 10). Every endpoint, field,
  query parameter and enum you use must exist there (or in the official docs at https://docs.paperless-ngx.com).
  If something is version dependent, gate it on the detected server version / API version.
- No fake data, no simulated features, no buttons that do nothing, no TODO stubs in shipped code paths.
  If a feature cannot be implemented, leave it out and list it in `TODO.md` under "Not implemented".
- No telemetry, no analytics, no ads, no hidden network calls. The app is distributed via Google Play: Google
  dependencies are allowed **only for push delivery** (Firebase Cloud Messaging, Play Integrity for registering
  with the operator-run "Paperdeck Push" relay `hosted-push/`) – no other Google/Firebase products.
- Self-hosted push stays a first-class option: the own push server (`push-server/`, incl. ntfy/UnifiedPush and
  FCM with own keys) must keep working and must never depend on or send data to the central relay. Users who pick
  it use no operator service at all.
- No hard-coded credentials, hosts, tokens or private addresses (never `192.168.*`, `daschmidt.at` in code/tests
  except as RFC 2606 examples like `paperless.example.com`).
- Never log secrets (tokens, passwords, Authorization headers, document content).
- Never claim a build/test passed unless you actually ran it and saw it pass.
- English for code, identifiers, commit messages (imperative). User-facing strings in **English and German**
  (`values/strings.xml` + `values-de/strings.xml`; push-server UI: both via simple i18n dict).
- Every changelog entry in English and German: `CHANGELOG.md` and `CHANGELOG.de.md` (same version headings and
  dates; German addresses the reader as "du").
- Commit author: `Solium <53835578+daschmidt1994@users.noreply.github.com>`.

## Layout
- `android/` – Gradle multi-module project (Kotlin, Compose, Material 3, Hilt, Room, Retrofit, WorkManager…)
  - `build-logic/` convention plugins, `app/`, `core/*`, `feature/*`
- `push-server/` – Python 3.13, FastAPI, SQLAlchemy 2, Alembic, pytest
- `hosted-push/` – central push relay run by the operator (Python, FastAPI, SQLite); contract `docs/dev/hosted-push-api.md`
- `docker/` – compose files and examples; root `docker-compose.yml` is the quick start
- `docs/` – user, self-hosting and developer docs (de + en)

## Commands
- Android (local toolchain): `export JAVA_HOME=/opt/data/tools/jdk21 ANDROID_HOME=/opt/data/tools/android-sdk;
  cd android && ./gradlew assembleDebug testDebugUnitTest lintDebug`
- Push server: `cd push-server && uv run --extra dev pytest -q && uv run --extra dev ruff check .`
