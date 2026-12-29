# Continuous integration and releases

## Checks

| Workflow | Trigger | Behaviour |
| --- | --- | --- |
| [App CI](../../.github/workflows/app-ci.yml) | PR, main push with app, automation, changelog or version-script changes, manual run | Release-tool unit tests, Flutter analysis and tests, Android debug builds of both distributions (GitHub APK as artifact), unsigned iOS build on macOS |
| [Push server CI](../../.github/workflows/push-server-ci.yml) | PR, main push with server, container, environment, schema or workflow changes, manual run | Python 3.13, locked uv environment, Ruff, pytest and Docker build in `push-server/` |
| [CodeQL](../../.github/workflows/codeql.yml) | PR, main, weekly, manual | Python and Actions analysis with no native build |
| [Dependency review](../../.github/workflows/dependency-review.yml) | Public PRs | Fails on new moderate or higher vulnerabilities. Private repositories skip this job. |
| [Trivy FS](../../.github/workflows/trivy-fs.yml) | PR, main, weekly, manual | Reports HIGH and CRITICAL findings as a SARIF artifact |
| [Release](../../.github/workflows/release.yml) | Tag push matching `v*.*.*` or manual dispatch with `tag` | Signed Android, iOS distribution or archive, gated GHCR image and GitHub Release |

In private repositories set the Actions **variable** `CODE_SECURITY_ENABLED=true`
only when GitHub Code Security and code scanning are available. This enables
CodeQL and SARIF uploads to the Security tab. Trivy still runs and retains
SARIF artifacts without that access. Public repositories enable the integrations by default.

[Dependabot](../../.github/dependabot.yml) checks `pub`, `uv`, `docker`,
`github-actions` and `gradle` weekly. When changing actions, check the repository's
latest release and the action metadata at the chosen tag. For `github/codeql-action`,
the latest release can represent a CLI bundle. Select a versioned action release
that contains the intended subdirectory.

All app jobs use [prepare-app](../../.github/actions/prepare-app/action.yml).
Flutter 3.50.3 resolves packages and then runs `dart run tool/merge_arb.dart`
and `flutter gen-l10n` in `app/`. The `app/**` filter includes `app/pubspec.lock`.
The Android setup adds Temurin 17, SDK platform 37.0 and Build Tools 37.0.0.
iOS CI runs `flutter build ios --no-codesign`. No CI jobs need live Paperless credentials.

The current tree differs from Dart's default 80-column formatting. A dry run
with `dart format --output=none --set-exit-if-changed lib test` in `app/`
reports changes. CI omits this gate to avoid requiring unrelated source edits.
Reconsider after a coordinated formatting pass.

## Android distributions

The same code ships twice, as Gradle product flavors (dimension `distribution`) of the same `applicationId`
`at.daschmidt.paperdeck`, signed with the same key:

| | `github` | `play` |
| --- | --- | --- |
| Delivered as | APKs on the GitHub release | `.aab` for Google Play |
| In-app updater, release check, update notification | yes | no (Play policy) |
| `REQUEST_INSTALL_PACKAGES`, updater FileProvider and Kotlin code | `android/app/src/github/` | absent (`src/play/` has a no-op) |
| "What's new" after an update | yes | yes |

Android builds **need `--flavor`** (there is no `default-flavor` in the pubspec, because it would also apply to iOS,
which has no schemes). Pass the matching `--dart-define`:

```sh
cd app
flutter run --flavor github                  # local development (DISTRIBUTION defaults to github)
flutter build apk --release --flavor github --dart-define=DISTRIBUTION=github
flutter build appbundle --release --flavor play --dart-define=DISTRIBUTION=play
```

`core/distribution.dart` treats a build as `play` if either the define or the flavor says so (`play` beats `dev`), so a forgotten define
cannot put the updater into a Play build. App CI fails if the Play APK requests `REQUEST_INSTALL_PACKAGES`.

Switching a device between the two channels is the user's concern. It only works in place when both are signed with
the same certificate (with Play App Signing: upload this key as the app signing key) and the new `versionCode` is not
lower. The split APKs carry Flutter's per-ABI `versionCode` offsets, the bundle does not, so moving from a split
GitHub APK to Play needs an uninstall.

### Dev test build

A third flavor, `dev`, is for trying a branch on a real phone before it is merged or released. It has its own
`applicationId` `at.daschmidt.paperdeck.dev`, the label "Paperdeck Dev" and an orange launcher icon, so it installs
next to the regular app and keeps its own accounts, settings and offline documents.

- App CI job `android-dev` builds it in release mode (arm64) on every PR and manual run and uploads
  `paperdeck-dev-<sha>.apk` as the artifact `paperdeck-dev` (14 days). The run summary links the download.
- Signed with a separate dev key from the secrets `PAPERDECK_DEV_KEYSTORE_BASE64` and
  `PAPERDECK_DEV_KEYSTORE_PASSWORD` (alias `paperdeck-dev`). The release key never reaches PR runs. Fork and Dependabot
  PRs have no secrets; the job then skips with a notice.
- `versionCode` is the workflow run number, so every newer dev build installs over the previous one.
- No self-updater (`src/dev/` has a no-op), no `app_update` push, no donation link.
- No Firebase or "Paperdeck Push" defines: FCM and Play Integrity are registered for the regular `applicationId`. Push
  through the own push server, FCM and Paperdeck Push therefore cannot be tested with the dev build.

```sh
flutter build apk --release --flavor dev --dart-define=DISTRIBUTION=dev   # needs PAPERDECK_KEYSTORE_* of the dev key
```

## Preparing a release

1. Check that the release commit passed the app and server workflows. Protect
   release tags and restrict write access. Tagged code runs with signing secrets.
2. Check the [secret inventory](../../README.md#github-secrets). The automatic
   token needs package write permission for the GHCR jobs and contents write
   permission for publication. For an existing package, grant this repository
   Actions access in the package settings.
3. For the first release, review the prepared `[1.0.0]` changelog section and add
   the publication date. For later stable releases add changes under `[Unreleased]`
   in `CHANGELOG.md` and `CHANGELOG.de.md` and run e.g.
   `./scripts/bump-version.sh 1.1.0`. This moves the notes of both into a dated
   section and increments the app build number. Review and commit all three
   files. GitHub release notes are taken from the English `CHANGELOG.md`. The server Python package maintains its own
   version.
4. Publish a tag on the reviewed commit. For `version: 1.1.0+2` the required
   tag is `v1.1.0`. To start manually, select **Release → Run workflow** and
   supply an existing tag. The workflow reads the tagged tree, checks its
   version and matching changelog section and passes the resolved commit to
   all builds. A manual run also publishes.
5. Check the downloads, container tags and optional TestFlight processing.
   Do not reuse a released tag or republish an older stable version over
   `latest`. When a job fails, inspect prior uploads and rerun only failed jobs.
   TestFlight can have accepted the build before a later step failed.

## Outputs and failure modes

- **Android** decodes the base64 keystore under `RUNNER_TEMP`, passes the
  `PAPERDECK_*` signing environment to Gradle and removes the keystore on exit.
  The four optional `FIREBASE_*` client values are passed individually as
  `--dart-define` to every Android release build. Set all four for FCM.
  The optional repository variables `HOSTED_PUSH_URL` (base URL of the relay,
  without `/v1`) and `PLAY_INTEGRITY_CLOUD_PROJECT` (Google Cloud project
  number) are passed the same way. "Paperdeck Push" is offered only on Android
  builds with FCM and a relay URL. Without a project number no integrity token
  is sent, which only a relay with `HP_INTEGRITY_MODE=off` accepts.
  The same defines go into both distributions. The job stages the `github`
  flavor's armeabi-v7a, arm64-v8a and x86_64 APKs and the universal APK for the
  GitHub release, then builds the `play` bundle, which is uploaded only as the
  workflow artifact `play-bundle` (there is no automated Play upload yet).
  Flutter applies ABI-specific version-code offsets. `apksigner verify` checks
  each APK. `jarsigner` checks the signed bundle. `SHA256SUMS` covers the four APKs.
- **iOS** uses production APNs entitlements. Missing any iOS signing secret
  selects `flutter build ipa --release --no-codesign` and an unsigned archive ZIP.
  With all four secrets, the job imports the P12 into a temporary keychain,
  checks the decoded profile against the team, bundle and APNs environment,
  installs the profile and uses `flutter build ipa --export-options-plist`.
  The runner removes the keychain and installed profile on exit. All three
  App Store Connect secrets enable the optional `xcrun altool` upload for a
  signed IPA. Missing credentials skip upload. Upload errors fail the job.
- **GHCR** builds `ghcr.io/daschmidt1994/paperdeck-push` for `linux/amd64`
  and `linux/arm64` with QEMU and Buildx, SBOM and provenance. Trivy checks both
  architectures and blocks on CRITICAL vulnerabilities, including unfixed
  issues. SARIF is collected even on findings. Stable tags publish `X.Y.Z`,
  `X.Y`, `X` and `latest`. A prerelease gets only its full version tag.
- **GitHub** downloads only the two mobile artifacts, verifies checksums and
  checks for the IPA or archive. After tagging the image, the job uses
  `gh release create --verify-tag --generate-notes` with the changelog section
  and image reference. [Release categories](../../.github/release.yml) group PRs
  by label. The release includes the GitHub APKs, sums and the iOS output.

## Local verification

From the repository root with actionlint, ShellCheck, Python and PyYAML installed,
run the checks below. The unit tests operate on temporary copies. Signing,
store uploads, multi-platform packaging and installation require separate
verification on the corresponding runners or devices.

```sh
python3 -c 'from pathlib import Path; import yaml; [yaml.safe_load(p.read_text()) for p in Path(".github").rglob("*.yml")]'
actionlint .github/workflows/*.yml
shellcheck .github/scripts/*.sh scripts/bump-version.sh
python3 -m unittest discover -s .github/tests
```

See [CONTRIBUTING.md](../../CONTRIBUTING.md) for Flutter and server checks.
