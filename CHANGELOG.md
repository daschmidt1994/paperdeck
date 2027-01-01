# Changelog

This project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and [Semantic Versioning](https://semver.org/). Dates indicate publication.

## [Unreleased]

### Added

- Paperdeck in the Android file picker: open the picker's side menu in any app and choose Paperdeck to browse recently
  added documents, inbox, offline copies, tags, correspondents, document types and saved views, or to search, and
  attach a document directly. Turn it off under Settings › Security. While the biometric lock is on, Paperdeck stays
  hidden there, because the picker cannot ask you to unlock.
- Scan first, attach later: a document you scan in Paperdeck appears at once under "Recent" in the Android file picker
  and in the side menu under Paperdeck › Recent scans, for 12 hours and also before Paperless has processed it. Other
  apps and web forms no longer have to wait in the background while the camera runs.

### Fixed

- Pick from Paperdeck: if the other app did not get the scan (Android can stop Chrome in the background while the
  camera runs; Chrome then shows "insufficient memory for the previous operation" and reloads the page), choose
  Paperdeck again: the scans of the last 12 hours are listed at the top and are handed over with one tap, without
  scanning again and before Paperless has finished processing them. Paperdeck also frees image memory before the
  scanner starts.

## [0.1.20] - 2026-12-31

### Added

- Pick from Paperdeck (Android): when another app or a web form asks for a file, choose Paperdeck in the file chooser
  and hand over a document directly, without downloading it first. Or tap "Scan" there: the scan is uploaded to
  Paperless and handed to the other app in one go. Offline, it waits in the upload queue until you open Paperdeck.

### Fixed

- A zoomed preview can be moved sideways again. Swiping used to switch to the next tab instead; while the preview
  is zoomed in, the tabs now change only by tapping them.
- Pinch with two fingers zooms the preview again, in addition to the zoom buttons. The pinch used to switch the tab.

## [0.1.19] - 2026-12-29

### Security

- Android no longer includes Paperdeck's data in Google backups or device-to-device transfers. Before, offline
  documents, the local cache and the upload queue could end up in the cloud backup. After moving to a new phone you
  sign in again (which was already needed for the stored credentials).

### Fixed

- Screen readers now announce the password and token visibility toggles, the remove button for custom headers, the
  page buttons in the trash and the clear button in quick edit.

### Changed

- Updated the archive, dio and image libraries. The push server and the Paperdeck Push relay are checked for
  formatting and known image vulnerabilities on every change.

## [0.1.18] - 2026-12-28

### Added

- Offline views: under Settings › Sync & storage › Offline views you pick saved views whose documents stay on the
  device. Syncs download new matches and remove a copy again once its document has left every selected view, for
  example when a workflow removes the tag of an expired ticket. Documents kept with "Keep offline" always stay. To
  keep a tag offline, create a saved view filtered on that tag.

## [0.1.17] - 2026-12-28

### Added

- "Keep offline" in a document's menu stores just that document on the device, also without automatic downloads.
  Offline documents show a badge in the list, and Settings › Sync & storage › Offline documents lists them with
  their size and lets you remove them. Syncs keep them up to date.

## [0.1.16] - 2026-12-28

### Added

- The GitHub build offers "Support Paperdeck" under Settings › Help & info, which opens the developer's PayPal
  page. Play Store and iOS builds have no donation link, as the store rules require.

### Changed

- The push server image runs on Python 3.15; the Android build uses Kotlin 2.4.21.

## [0.1.15] - 2026-12-26

### Added

- The language (System default, Deutsch, English) can be chosen before signing in, and on Android 13+ also under
  Android Settings › Apps › Paperdeck › Language. Both places stay in step, and home-screen widgets and
  notifications follow the choice.
- Paperdeck is also prepared for Google Play. That build has no self-updater (the store updates it); the APK from
  GitHub releases keeps it.
- "What's new" shows the release notes once after an update and stays available under Settings › Help & info.
- The GitHub build asks once for the notification permission so that update notifications can appear.
- **Paperdeck Push**: optional central push relay (`hosted-push/`) for Play Store builds. New documents and reminders
  arrive without running an own push server; the relay only learns document numbers, titles are loaded from your
  own Paperless. The self-hosted push server remains fully supported and now coexists with it on one Paperless.
- Android notifications are bundled per category with a summary ("3 new documents").
- A new app release is announced once by a notification in its own "App updates" channel (checked on app start and
  resume, only with the automatic update check enabled).

### Changed

- Devices set to a language other than German or English now show Paperdeck in English instead of German.
- Tapping a notification removes it and marks the event read; reading it in the notification history also removes it.

### Fixed

- Push server: a new document in the inbox now produces one notification instead of two.

## [0.1.14] - 2026-12-24

### Added

- Merge documents in a chosen order and create, share or revoke public links with optional expiry.
- Edit pages of PDF documents: rotate, delete, reorder and split, then replace the document or save new ones
  (Paperless-ngx 2.18 or newer).
- Reprocess one or several documents (run OCR and automatic matching again).

### Changed

- Dependencies refreshed: pdfrx 3.8.2 (PDF viewer fixes), image 4.14, archive 4.8; push server FastAPI 0.168.4,
  Starlette 1.11.2, psycopg 3.3.11; Android Gradle Plugin 9.5.3, Gradle 9.9.4, desugar_jdk_libs
  2.1.5. An OSV audit of all locked pub, PyPI, Maven and GitHub Actions dependencies found no known vulnerabilities.
- Removed the unused `cupertino_icons` dependency (smaller app).

### Security

- GitHub Actions are pinned to full commit SHAs, and the Gradle wrapper download is verified by its SHA-256 checksum.
- Dependabot groups minor/patch and security updates per ecosystem.
- Push server image: pip is removed from the runtime image. Its vendored copies of urllib3, msgpack and setuptools
  carried known HIGH vulnerabilities (the server itself already used fixed versions). CI now fails when the built
  image contains a fixable HIGH/CRITICAL vulnerability.

## [0.1.13] - 2026-12-23

### Changed

- Scanner: colour and document mode now clean paper texture to pure white (like dedicated scanner apps), so scans
  no longer show a faint grey haze; faint pencil and stamp ink stays visible.

## [0.1.12] - 2026-12-22

### Added

- Pay via GiroCode: "Pay (GiroCode)" in the document menu builds an EPC SEPA credit transfer QR code that banking apps
  scan to prefill the transfer. Beneficiary, IBAN, BIC, amount and reference are taken from mapped custom fields or
  detected in the OCR text (IBANs checked with mod-97, your own IBANs ignored) and can be reviewed and edited; all
  fields can be copied and the code shared as an image. Field mapping and own IBANs per account in the settings.
- Reminders & deadlines: manage the push server's reminders in the app (Settings → Notifications → "Reminders &
  deadlines"): invoice due/overdue, contract expiry and notice period from a date custom field, inbox items waiting
  too long, and custom one-time or recurring reminders, with priority, repeat interval and document filters.
- "Remind me…" in the document menu (tomorrow, in 3 days, 1 week, 1 month or a chosen date); the document shows a chip
  with its next pending reminder.
- Notification centre: reminder events have their own icons.

## [0.1.11] - 2026-12-21

### Added

- Share target: Paperdeck appears in Android's "Share" menu for PDFs, images and the other file types Paperless-ngx
  consumes (Office/OpenDocument, CSV, RTF, e-mail). Shared files go through the same metadata form and upload queue
  as a picked file, for the active account, after the app lock; several files can be shared at once.

## [0.1.10] - 2026-12-21

### Fixed

- The update screen (opened from the "update available" notification or the banner) showed "No update available"
  because it only used the result of the last automatic check; it now asks GitHub every time it opens.

### Changed

- Notification centre: notifications about documents that were deleted or moved to the trash say so instead of
  showing only "Document #id".
- Update screen shows the installed version when no update is available.

## [0.1.9] - 2026-12-21

### Changed

- Quick-access widget redesigned for a single row: round Scan and Search buttons on the left, the number of documents
  in the inbox on the right (tap opens the inbox). Labels no longer get cut off.

## [0.1.8] - 2026-12-21

### Added

- Second home-screen widget "Paperdeck Schnellzugriff": a 4x1 bar with Scannen, Suchen and Posteingang (with unread
  badge), each one tap away.

## [0.1.7] - 2026-12-20

### Added

- Android home-screen widget (resizable 2x1 to 5x3): inbox and document counts, up to three latest inbox titles
  (can be hidden in Settings › Appearance › Home-screen widget), buttons for scanning and uploading, taps open the inbox or the document.
  Updated by the app when data loads, after uploads, on push notifications, account switch and logout.

### Changed

- New launcher icon: stacked documents on the Paperdeck blue (adaptive icon with themed monochrome variant on
  Android 13+, iOS icon set); app name shown as "Paperdeck".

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
