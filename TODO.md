# TODO / progress

Legend: ✅ done and verified (build/test actually ran) · 🟡 implemented, not yet verified on a device/server · ⬜ open · ❌ not implemented (with reason)

## Core Infrastructure

- ✅ Paperless-ngx API captured from a live 3.6.2 server (API v10): `docs/research/paperless-ngx-3.6.2-openapi.json`
- ✅ Architecture, compatibility matrix, security concept: `docs/dev/app-architecture.md`, `docs/dev/security.md`
- ✅ Flutter 3.50.3 stable (Dart 3.14.3) base established
- ✅ GitHub Actions CI/CD pipeline: analyze+test, Android debug build, iOS build

## App Signing & Release

- ✅ Android Gradle signing config (`key.properties` + env var keystore)
- ✅ iOS Podfile with deployment target iOS 15.0; ExportOptions plists
- ✅ iOS entitlements file with APNs configuration
- ✅ CI release workflow (Android APK/AAB + IPA/XCArchive + GHCR push-server image)
- 🟡 First real signed release — needs keystore + iOS certificates set as secrets

## Push Server (`push-server/`)

- ✅ Core, REST API, admin UI, sync/webhook/reminders/delivery, CLI
- ✅ Alembic migration on empty SQLite
- ✅ ruff + pytest in CI
- ✅ Docker multi-arch build in CI
- 🟡 Integration tests marked `@pytest.mark.paperless` against a real Paperless-ngx (no such tests written yet)
- ❌ Backup/restore of PostgreSQL via the CLI (documented `pg_dump`/`pg_restore` instead)
- ❌ App-side registration flow (Android app not part of this branch)

## Documentation

- ✅ README.md (comprehensive, bilingual)
- ✅ docs/dev/ci.md (workflow documentation)
- ✅ docs/dev/decisions.md (ADRs for all major tech choices)
- ✅ CHANGELOG.md (Keep a Changelog format)
- ⬜ User-facing docs for push server setup (extend existing selfhosting/*.md)
- ⬜ Contribution guide (CONTRIBUTING.md)
- ⬜ Security advisory template (.github/SECURITY.md)

## Remaining Tasks

- [ ] Add CONTRIBUTING.md with development setup instructions
- [ ] Add .github/SECURITY.md with security policy
- [ ] Run first end-to-end TestFlight build (requires iOS certificates)
- [ ] Configure Apple Developer team provisioning for TestFlight
- [ ] Generate Android keystore and upload secrets to GitHub
- [ ] Verify ProGuard keep-rules are sufficient when minify is enabled
