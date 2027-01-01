# Paperdeck app – architecture and conventions

Native Flutter client (Android + iOS) for an existing Paperless-ngx server. Monorepo `daschmidt1994/paperdeck`,
applicationId / bundle id `at.daschmidt.paperdeck`, license GPL-3.0-only.

## Technology decisions

| Concern | Choice | Why |
| --- | --- | --- |
| UI toolkit | Flutter 3.50, Material 3 (`package:material_ui`) | one native-rendered code base for Android + iOS, matches the Material design of the reference screenshots; no WebView |
| State | Riverpod 3 (`Notifier`, `AsyncNotifier`, `FutureProvider.family`) | compile-safe dependency graph, easy overrides in tests, no code generation |
| Navigation | go_router 18 with `StatefulShellRoute.indexedStack` | four persistent tabs, deep links (`/documents/<id>?account=<id>`) for push notifications |
| HTTP | dio 5 + custom `HttpClient` (`core/api/http_factory.dart`) | upload/download progress, cancellation, own CA, mTLS, fingerprint pinning for self-signed servers |
| Secrets | flutter_secure_storage (iOS Keychain, Android Keystore-backed) | tokens, header values, client certificates never touch plain storage |
| Preferences | shared_preferences | non-secret UI settings only |
| Offline cache | sqflite (`core/storage/cache_db.dart`) | JSON response cache per account, offline document index, upload queue, sync log |
| PDF | pdfrx (PDFium) | fast native rendering, text search, zoom, works offline from a local file |
| Scanner | cunning_document_scanner (ML Kit Document Scanner on Android, VisionKit on iOS) | automatic edge detection, perspective correction, multi-page; result combined into one PDF with `package:pdf` |
| Push | APNs (iOS, native method channel), FCM (Android, optional, build-time config), UnifiedPush (Android, optional) | either the self-hosted push server, which talks to the platform services directly, or (opt-in, Android) the operator's "Paperdeck Push" relay |
| Localisation | gen-l10n (ARB), English + German | parts per feature merged by `tool/merge_arb.dart` |

## Layers

```
lib/
  main.dart                 bootstrap (SharedPreferences, CacheDb, ProviderScope)
  app/                      MaterialApp, router, shell (top bar + bottom navigation)
  core/
    api/                    PaperlessClient, models, DocumentQuery, ApiException, TLS factory, ServerAccount
    accounts/               AccountStore (secure storage), SessionNotifier (multi-instance login/switch/logout)
    data/                   cachedFetch + providers (labels, custom fields, statistics, saved views, lookup), document filter
    storage/                AppSettings, CacheDb
    theme/                  AppTheme (light + dark from one seed)
    widgets/                shared widgets (EmptyState, ErrorView, AsyncView, ExpandableSectionCard, TagChip, DocumentThumbnail …)
  features/<feature>/       screens + feature-local providers
  l10n/                     parts/*.json → app_en.arb/app_de.arb → gen/
```

Rules:
- Data access only through `PaperlessClient`; cached reads through `core/data/repository.dart`.
  `cachedFetch` serves the last stored copy only on *network* errors and marks it (`Cached.fromCache`), the UI then
  shows `OfflineBanner`. Other errors surface.
- Every endpoint/parameter must exist in `docs/research/paperless-ngx-3.6.2-openapi.json`. Version differences
  are gated on `PaperlessClient.apiVersion` (negotiated at login: `min(server X-Api-Version, 10)`).
- Errors: catch `ApiException`, show `errorMessage(context, e)` / `showErrorSnack`. Loading, empty and error
  states use `AsyncView`, `EmptyState`, `ErrorView`.
- Import Material from `package:material_ui/material_ui.dart` (the framework's `package:flutter/material.dart` is
  deprecated since Flutter 3.47); Cupertino-only symbols from `package:cupertino_ui/cupertino_ui.dart`.
- Strings: each feature owns `lib/l10n/parts/<feature>.en.json` + `<feature>.de.json`. After editing run
  `dart run tool/merge_arb.dart && flutter gen-l10n`; never edit `app_*.arb` by hand. Use `context.l10n`.
- Screens inside a feature navigate with `Navigator.push(MaterialPageRoute(...))`; only deep-linkable screens get
  a route in `app/router.dart`.
- No secrets in logs. No hard-coded hosts. Certificate verification is never disabled.

## Push modes

An account uses at most one of the two:

- **Own push server** (`features/push/`): the server holds the reminder rules and event history.
- **Paperdeck Push** (`features/push/hosted/`, contract `hosted-push-api.md`): offered only when built with
  `--dart-define=HOSTED_PUSH_URL` and FCM. The app creates the Paperless workflow itself, builds notification texts
  from the user's server, keeps reminder rules in the cache DB and syncs only keys, times and document ids
  (`features/reminders/hosted_occurrences.dart`, same rule semantics as `push-server/app/reminders.py`).

## Android notifications

Everything is delivered as data and shown by `showNotification` (`features/push/push_notifications.dart`). Each
`PushCategory` has a channel and a group; `notification_groups.dart` keeps the group summaries in step with the
notifications Android still shows (lines and tap payloads are stored in `push_events.db`, the notification id is a hash
of the event id). `notification_tap.dart` defines what a tap marks read and where it leads. The app's own update
notification is posted on start and resume only; there is no background work for it.

## Distributions

`core/distribution.dart` (`distributionProvider`) says whether this is the `play` or the `github` build; see
[ci.md](ci.md#android-distributions). Every updater entry point hangs off `updatesSupportedProvider`, which is false in
Play builds: no settings rows, banner, `/update` route, GitHub request, update notification or channel. Gate anything
new that is updater-related on it.

"What's new" (`features/whatsnew`) reads the running version's section from the bundled `assets/CHANGELOG.md`, or from
`assets/CHANGELOG.de.md` when the app language is German and that file has the section (symlinks to the repository's
changelogs, so no network and nothing to generate). `app/startup_prompts.dart` shows it once after an update and then, in the GitHub build, explains and requests the notification permission for update
notifications (Android 13+, at most once).

## Multiple instances

`ServerAccount` (non-secret, JSON list in secure storage) + `AccountSecrets` (token, header values, CA, client
certificate). `SessionNotifier.login` exchanges username/password for the user's API token via `POST /api/token/`
(the password is not stored) or accepts a pasted token, probes `/api/documents/` for `X-Api-Version`, and makes the
account active. Switching recreates the client; all caches are keyed by account id.

## Pick from Paperdeck (Android)

`PickActivity` answers `GET_CONTENT`, so Paperdeck appears in other apps' file choosers. It is separate from
`MainActivity` (own engine, runs in the caller's task, returns a result, ignores shares and widget taps). Its request
arrives over `paperdeck/pick` before `runApp`; `features/pick` then shows only the pick screen and skips the normal
app's background wiring. The app lock applies as usual.

- Results are copies in `cache/picked/<uuid>/`, named after the document title and served by `PickedFileProvider`,
  which exposes nothing else. Copies older than a day are removed on the next pick.
- A scan is written to the upload queue first, then sent once (up to 30 s, can be skipped). What is left is sent when
  the main app next runs; there is no background upload worker.
- Only `GET_CONTENT`; apps that use `OPEN_DOCUMENT` get the documents provider below.
- iOS has no equivalent without a File Provider extension, which the app does not have.

## Android file picker (documents provider)

`PaperdeckDocumentsProvider` makes Paperdeck a read-only source in the system's file picker (Storage Access Framework).
The Kotlin side only translates; ids, folders, access rules and downloads live in
`features/documents_provider/documents_provider_service.dart`.

- **Bridge**: `DartBridge` starts one headless engine with the entry point `documentsProviderMain` (`main.dart`) and
  keeps it for the life of the process. Binder threads wait for the answer, the main thread never does. Only the
  plugins that code uses are registered by hand: with all of them, the UnifiedPush plugin would take the app for
  running and background pushes would be lost.
- **Listings** wait up to 3 s, then return with `EXTRA_LOADING` and notify the picker once Dart has answered. Android
  reports a provider that blocks the picker for 20 s as not responding, so roots, rows and thumbnails give up after 15 s.
- **Access**: every call checks the stored settings first. With the app lock on or "Show in Android file picker" off
  there are no roots, and permissions other apps kept from earlier stop working too. `picker_roots.dart` tells the
  picker when that or the account list changes, after the change is stored.
- **Recent scans**: every scan is also copied to `cache/picked/scan-<uuid>/` (`kept_scans.dart`) and offered for 12 hours
  in a second root, `scans`. It is the only one with `FLAG_LOCAL_ONLY`, because the picker's "Recent" screen ignores
  all other roots. That screen also asks only the roots known when it opens, so this root is there without scans too.
  Its listing is never cached or returned with `EXTRA_LOADING`; a new scan notifies the listing, not the roots.
  Known gap: on a Xiaomi phone the scans still do not show up on "Recent" (cause unknown), only under Paperdeck itself.
- **Ids**: `<accountId>/<node>` or `<accountId>/<node>/<id>` (`provider_ids.dart`). Other apps keep them: do not change
  the scheme.
- **Data**: the cache database is opened a second time, read-only (`CacheDb.openReadOnly`). Downloads and thumbnails go
  to `cache/provider/<account>/` and are removed after an unused day or on logout.
- iOS would need a File Provider extension; there is none.

## Commands (local)

```sh
export PATH=/opt/data/tools/hostcc:/opt/data/tools/flutter/bin:$PATH PUB_CACHE=/opt/data/.pub-cache
cd app
dart run tool/merge_arb.dart && flutter gen-l10n
flutter analyze
flutter test                     # unit + widget tests
PAPERLESS_TEST_URL=... PAPERLESS_TEST_TOKEN=... flutter test test/live   # read-only smoke test against a real server
```

`/opt/data/tools/hostcc` is a host-only `clang` shim (gcc) needed by Dart build hooks in this container; CI uses
the runner's toolchain. Android/iOS release builds run in GitHub Actions only.
