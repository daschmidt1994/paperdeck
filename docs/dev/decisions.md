# Architecture Decision Records (ADRs)

Decisions about technology choices, patterns, and trade-offs for Paperdeck.

---

## 001 – Framework: Flutter for cross-platform mobile

- **Status:** Accepted
- **Date:** 2024-01

We chose Flutter because we need native performance on both Android and iOS
from a single codebase, and because it supports our requirements:
Material 3 theming, offline-first architecture, PDF rendering (pdfrx),
and camera/scanner access through mature plugins.

Alternatives considered: React Native (weaker scanner plugin ecosystem),
Swift/Kotlin native (doubles development effort).

## 002 – State Management: Riverpod

- **Status:** Accepted
- **Date:** 2024-01

Riverpod gives us compile-time-safe providers, great testing story, and
integration with Riverpod AsyncValue for loading/error states. The generator
(`riverpod_generator`) reduces boilerplate.

Alternative considered: Provider (older, less type-safe); BLoC (more verbose).

## 003 – HTTP Client: dio

- **Status:** Accepted
- **Date:** 2024-01

dio provides interceptors (auth token refresh, error handling),
mimetype support, form data, request cancellation, and certificate pinning —
all needed for Paperless-ngx API interaction.

## 004 – Local Database: sqflite

- **Status:** Accepted
- **Date:** 2024-01

SQLite via sqflite is battle-tested on both platforms, small footprint,
and works well with sqflite_common_ffi for desktop testing.

## 005 – PDF Rendering: pdfrx + pdfium WASM

- **Status:** Accepted
- **Date:** 2024-01

pdfrx wraps pdfium (the Chromium PDF renderer) via WebAssembly, providing
fast, hardware-accelerated PDF viewing entirely within the Dart sandbox.
No native library calls needed — works consistently across Android, iOS,
and future web/desktop targets.

## 006 – Document Scanner: cunning_document_scanner

- **Status:** Accepted
- **Date:** 2024-01

cunning_document_scanner offers automatic edge detection, corner cropping,
and preview — better UX than manual capture with mobile_scanner for document
upload flows. Mobile_scanner is used in parallel for QR-code scanning.

## 007 – Push Transports: APNs + FCM + UnifiedPush

- **Status:** Accepted
- **Date:** 2024-01

Three transport layers ensure coverage:
- **APNs** (Apple Push Notification Service) for iOS
- **FCM** (Firebase Cloud Messaging) for Android (Google Play devices)
- **UnifiedPush** (F-Droid compliant) for community/F-Droid Android installs

The push server mediates between all three, storing device tokens in SQLite
and routing push events based on platform capabilities.

## 008 – Self-hosted Only: No Public Infrastructure

- **Status:** Accepted
- **Date:** 2024-01

Paperdeck is designed to work entirely with self-hosted infrastructure.
Users run their own Paperless-ngx server and optionally their own push server.
No third-party accounts are required for core functionality. Push notifications
can use free tiers (FCM, APNs have no cost) but are not essential.

## 009 – CI/CD: GitHub Actions with Manual Tags

- **Status:** Accepted
- **Date:** 2026-12

We use GitHub Actions for CI (pr/push triggers) and a manual tag-based
release flow (`v*.*.*`). No automated version bumping tools (e.g. release-please) —
instead a simple `scripts/bump-version.sh` updates all version strings and
CHANGELOG entries. This keeps the pipeline transparent and easy to debug
when something goes wrong in a monorepo with multiple languages.

## 010 – Dependency Review: Private-Repo Aware

- **Status:** Accepted
- **Date:** 2026-12

GitHub's `dependency-review-action` requires GH Advanced Security which
doesn't exist on private repos. The workflow gates this job behind
`if: !github.event.repository.private`, making it auto-enable once the
repo is public.

## 011 – R8 Minification: Disabled by Default

- **Status:** Accepted
- **Date:** 2026-12

R8 minify/shrink is kept off for release builds until each plugin's
ProGuard requirements are audited. If crashes appear post-shrink,
conservative keep-rules are added per-plugin (see `proguard-rules.pro`).

## 012 – Android minSdk: 26 (Android 8.0)

- **Status:** Accepted
- **Date:** 2026-12

Plugin chain analysis:
- `mobile_scanner`: requires API 26+
- `cunning_document_scanner`: requires API 26+
- `local_auth`: requires API 26+
- `pdfrx`: requires API 26+
- `flutter_local_notifications`: recommends API 23+, but plugin chain raises to 26

Minimum install base on these: ~95% of active Android devices.
