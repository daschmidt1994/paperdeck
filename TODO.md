# Integration and release checklist

## Checked in this worktree

- [x] Run Flutter localization generation, analysis, unit tests and read-only Paperless smoke tests.
- [x] Run the push service test suite and Ruff against the locked environment.
- [x] Check native minimums against resolved plugin declarations and parse the Runner signing configuration.
- [x] Parse workflow YAML, check action metadata, lint workflows and exercise version, changelog and profile handling.
- [x] Document the signing inputs, setup, contribution and private reporting paths.

## Before the first public release

- [ ] Integrate document browsing, search, labels, inbox, uploads, settings and push registration. Retest the combined app, account isolation and offline paths.
- [ ] Verify the push worker's server configuration, APNs and FCM registration and Android notification permission handling. Align the root Compose image and update repository with the new package name.
- [ ] Run hosted Android debug, iOS unsigned and server container builds. Confirm release builds reject absent keys and local debug signing remains opt-in.
- [ ] Verify signed APKs and bundle on CI with the existing Android secrets. Test installation and upgrade using the same APK variant.
- [ ] Test an unsigned iOS archive, then provision Apple signing and App Store Connect credentials for the signed route. Confirm TestFlight processing and APNs production delivery.
- [ ] Check GHCR package permissions, both architecture scans, attestations and release assets after publication. Exercise backup and restore on a disposable deployment.
- [ ] Capture original, anonymized app screenshots for `docs/screenshots/` and date the first changelog entry at release.
- [ ] Evaluate release shrinking on physical devices once scanner, PDF, notifications and authentication are integrated.
