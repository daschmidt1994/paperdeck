# Changelog

This project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and [Semantic Versioning](https://semver.org/). Dates indicate publication.

## [Unreleased]

## [0.1.6] - 2026-12-20

### Changed

- Scanner: leftover borders after the automatic crop (desk, shadow wedges) are trimmed; new image modes Document
  (default: shadows removed, white paper, black text), Black & white, Colour and Original, selectable for the whole
  scan and per page with a live preview; full-screen page viewer with zoom; photos can be imported in the scanner.
  Defaults in Settings › Scanner & upload.
- Scanned PDFs get real page sizes (A4/Letter or derived from 300 dpi) instead of 72 dpi pixel-sized pages, with up to
  3508 px per page, so OCR in Paperless works better.

### Fixed

- In-app update refused to install because `SHA256SUMS` listed `./name`; release notes now render wrapped list items
  correctly and hide HTML comments.

### Changed

- Scanner: pages are cleaned up like a scanner app: leftover desk/shadow borders are trimmed, shadows and uneven light
  are removed, paper becomes white and text black (modes Document, Black & white, Colour, Original; default and
  automatic trimming in Settings). Photos can be imported inside the scanner.
- Scan review shows the enhanced pages, lets you pick the mode per page, toggle trimming, open a zoomable full-screen
  page viewer and shows the estimated size.
- Scanned PDFs now have real page sizes (A4/Letter or 300 dpi) instead of 72 dpi, up to 3508 px per page.

## [0.1.5] - 2026-12-20

### Changed

- Notification centre shows the Paperless title of the referenced document instead of "Document #id" (looked up live;
  falls back to the number when offline).
- README with screenshots of the real app screens (demo data), badges and an up-to-date feature list; issue templates
  and contributing guide.

## [0.1.4] - 2026-12-20

### Added

- In-app updates (Android): Paperdeck checks GitHub Releases (automatically at most every 12 hours, or manually in
  Settings › Help & info), shows a banner on the dashboard and a dot on the settings icon, displays the release notes
  and downloads, verifies (SHA256SUMS) and installs the APK for the device's ABI. The push server's "update available"
  notification opens the update screen.
- Notification centre: bell with unread badge in the top bar; history of the push notifications of the paired push
  server grouped by day, unread filter, mark read / mark all read, tap opens the document; refreshes when a push
  arrives while the app is open; last page cached for offline use. Tapping a system notification marks its event read.
- Receipt scanner in "Add document": digital receipt links (PDF/image are downloaded without Paperless credentials)
  and Austrian RKSV receipt codes (turned into a one-page PDF with date, register, receipt number and amounts per tax
  rate). Review before upload; default tags, correspondent and document type in Settings › Scanner & upload.

## [0.1.3] - 2026-12-20

### Added

- Release APKs are built with Firebase Cloud Messaging: push notifications arrive directly in Paperdeck, no extra
  distributor app needed (UnifiedPush stays available).

### Fixed

- Push server reports the release version in /healthz and the admin UI instead of always 0.1.0.

## [0.1.2] - 2026-12-20

### Fixed

- Push server: creating a pairing token on the web page (App pairing) failed with an internal server error.

## [0.1.1] - 2026-12-20

### Added

- Quick edit: tapping the tag row or the correspondent line of a document card (documents, inbox, search) or the
  header of the document view opens a sheet with all tags, correspondents and document types as chips. Every tap is
  saved immediately; searching shows matches across all three and offers to create a missing tag.

## [0.1.0] - 2026-12-20

First test release. Android is the primary target; iOS builds are best effort.

### Added

- Native Flutter client for an existing Paperless-ngx server (API v3–v10), German and English, light and dark mode.
- Login with username/password (exchanged for the API token) or API token; several Paperless instances; secrets
  in the Android Keystore / iOS Keychain; extra request headers, own CA, client certificates (mTLS) and explicit
  approval of a self-signed certificate fingerprint.
- Dashboard with document and inbox counts, document types, saved views with counts and file type statistics.
- Documents: paginated list (detailed, compact, grid), search, filters, sorting, saved views, multi-select bulk
  actions, full-text search with suggestions and highlights, detail view with integrated PDF viewer, metadata,
  OCR text and notes, editing incl. all custom field types, delete, download and share.
- Labels: manage tags (colours, inbox tag, parents), correspondents, document types, storage paths and custom fields.
- Inbox with swipe to mark as done (with undo), delete and "mark all as done".
- Upload of files and camera scans with automatic edge detection, multi-page PDF assembly, metadata form,
  consumption task tracking, offline upload queue and a tasks screen.
- Settings: accounts, appearance, scanner, offline sync with Wi-Fi-only downloads, storage usage, ZIP export,
  trash, biometric app lock, screenshot protection (Android) and help.
- Push notifications via the self-hosted push server: pairing by QR code, FCM or UnifiedPush on Android, APNs on
  iOS, rules, history; tapping a notification opens the document.
- Push server (FastAPI, Docker, amd64/arm64): users, devices, Paperless instances, webhook and polling detection,
  rules, reminders, deduplication, APNs/FCM/UnifiedPush/ntfy delivery, admin UI, health checks.
- GitHub Actions: app and server checks, signed Android APKs/AAB, optional iOS archive/IPA/TestFlight,
  multi-arch GHCR image with SBOM, provenance and Trivy scan, Dependabot, CodeQL.
