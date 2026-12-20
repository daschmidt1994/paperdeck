# CI/CD Overview

This document describes all GitHub Actions workflows in `.github/workflows/`.

## Quick Reference

| Workflow       | Trigger                                  | Jobs                                    |
|----------------|------------------------------------------|-----------------------------------------|
| `app-ci.yml`   | PR / push main / dispatch                | analyze+test, build-android-debug, build-ios |
| `push-server-ci.yml` | PR/push on `push-server/**`        | ruff + pytest, Docker multi-arch build  |
| `release.yml`  | Tag `v*.*.*` or manual dispatch          | Android APK/AAB, iOS IPA/XCArchive, push-server image, GH Release |
| `codeql.yml`   | PR/push main / weekly cron               | Python + Actions security analysis      |
| `trivy-fs.yml` | PR/push main / Monday cron               | Workspace filesystem scan → SARIF       |
| `dependency-review.yml` | PR only (public repos)          | Dependabot-style dependency auditing    |

## app-ci.yml (Flutter App)

**Triggers:** pull_request (main), push main, workflow_dispatch  
**Filtering:** paths `app/**`, `.github/workflows/app-ci.yml`, `pubspec.lock`

### Jobs

1. **analyze-test** (ubuntu-latest)
   - Checkout + Flutter setup (`subosito/flutter-action@v2.24.0`, channel stable, version pinned to 3.50.3)
   - `flutter pub get`
   - `dart run tool/merge_arb.dart` — regenerates arb files from source of truth
   - `flutter gen-l10n` — generates Dart localisation classes from arb files
   - `dart format --set-exit-if-changed` — verifies formatting
   - `flutter analyze --fatal-infos` — fails on lint warnings/info
   - `flutter test` — runs all unit/widget tests

2. **build-android-debug** (ubuntu-latest, Java 21)
   - Builds debug APK with `-Ppaperdeck.allowDebugSigning=true` (explicit opt-in)
   - Split per ABI: `armeabi-v7a`, `arm64-v8a`, `x86_64`
   - Uploaded as artifact

3. **build-ios** (macos-latest)
   - Builds iOS with `--no-codesign` for CI testing
   - Zips Runner.app and uploads as artifact

## release.yml (Tag-Based Releases)

**Triggers:** push tag `v*.*.*` or workflow_dispatch with version input

### Pre-checks
- Verifies git tag matches `version:` in `app/pubspec.yaml`
- Fails immediately if mismatched

### android-release (signed builds)
1. Flutter 3.50.3 + Java 21 + Gradle cache
2. Decodes `ANDROID_KEYSTORE_BASE64` secret to temp PKCS#12 file
3. Runs merge_arb + gen-l10n pipeline
4. Builds debug APK (pipeline sanity check)
5. Builds signed release APKs (split per ABI) + AAB
6. Verifies signatures with `apksigner verify --verbose`
7. Computes SHA-256 checksums alongside artifacts
8. Cleans up keystore on completion

### ios-release (with/without signing keys)
Matrix strategy: two variants — full codesign when secrets present, unsigned xcarchive otherwise.

**Full codesign path:**
1. Imports certificates via `apple-actions/import-codesign-certs@v7.2.0`
2. Switches Runner.entitlements from `development` → `production`
3. Builds `.ipa` using ExportOptions-AppStore.plist
4. Uploads to TestFlight via `xcrun altool` if AS Connect API keys are set

**Unsigned fallback:**
- Builds `xcarchive` with `CODE_SIGNING_REQUIRED=NO`

### push-server-image
1. Multi-arch (amd64 + arm64) docker buildx push to GHCR
2. Semver tagging: `X.Y.Z`, `X.Y`, `X`, `latest`
3. Provenance metadata + SBOM attestation
4. Trivy CRITICAL/HIGH scan → SARIF upload to Security tab

### create-release
- Downloads Android artifacts
- Generates release notes from CHANGELOG.md header
- Creates GitHub Release with APK/AAB assets
- Skipped for workflow_dispatch events

## Push Server CI

Runs on every PR/push touching `push-server/**`:
- `uv sync --all-extras` for deps
- `ruff check .` + `ruff format --check .`
- `pytest -q` (all tests)
- On non-PR: multi-arch Docker build with GHA caching

## Dependabot

Configured in `.github/dependabot.yml` — weekly updates:
- **pub** (Dart) in `/app`
- **pip** (Python) in `/push-server`
- **docker** in `/push-server` (Dockerfile base images)
- **github-actions** in `/` (root)
- **gradle** in `/app/android`

All grouped under a single `weekly` schedule; labels assigned for triage.

## Action Pinning Strategy

Every `uses:` reference uses a concrete tag resolved at creation time:

| Action                              | Pinned To         | Source                        |
|-------------------------------------|-------------------|-------------------------------|
| actions/checkout                    | @v7.0.1           | latest release tag            |
| actions/setup-java                  | @v6.3.0           | latest release tag            |
| actions/upload-artifact             | @v7.0.2           | latest release tag            |
| actions/download-artifact           | @v8.0.2           | latest release tag            |
| subosito/flutter-action             | @v2.24.0          | latest release tag            |
| apple-actions/import-codesign-certs | @v7.2.0           | latest release tag            |
| apple-actions/upload-testflight-build| @v5.9.0          | latest release tag            |
| softprops/action-gh-release         | @v3.1.0           | latest release tag            |
| docker/*                            | @v7.4.0 etc.      | latest release tag            |
| aquasecurity/trivy-action           | @v0.36.0          | release tag (no moving vN)    |
| gradle/actions/setup-gradle         | @v6.5.0           | https://github.com/gradle/actions/releases |
| github/codeql-action                | @codeql-bundle-v2.27.7 | fixed bundle version   |

See [`android-ci-release`](../skills/software-development/android-app-builds/references/android-ci-release.md)
for detailed action-pinning methodology.
