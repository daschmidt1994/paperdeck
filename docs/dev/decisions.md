# Engineering decisions

The [app architecture](app-architecture.md) covers state, networking, data and UI.
These decisions apply to the pinned Flutter 3.50.3 toolchain and the plugin versions
resolved by `app/pubspec.lock`. Recheck the floors when that lockfile changes.

## 1. Derive platform minimums from the actual plugins

Run `flutter pub get` in `app/` and use the plugin paths in
`.flutter-plugins-dependencies`. The Android Gradle files and the iOS or shared
Darwin podspecs yielded the following values. The Firebase Gradle scripts
delegate to `android/local-config.gradle`. The iOS Swift package manifests
also fit within iOS 15.

| Android minimum | Resolved plugins |
| --- | --- |
| 24 | cunning_document_scanner, firebase_core, firebase_messaging, flutter_local_notifications, flutter_plugin_android_lifecycle, flutter_secure_storage, local_auth_android, shared_preferences_android, url_launcher_android |
| 23 | mobile_scanner |
| 21 | android_file_picker, connectivity_plus, jni, jni_flutter, share_plus |
| 19 | package_info_plus, sqflite_android |
| 16 | unifiedpush_android |

| iOS minimum | Resolved plugins |
| --- | --- |
| 15.0 | firebase_core, firebase_messaging, pdfium_flutter |
| 14.0 | file_picker_darwin |
| 13.0 | cunning_document_scanner, flutter_local_notifications, flutter_secure_storage_darwin, local_auth_darwin, share_plus, shared_preferences_foundation, url_launcher_ios |
| 12.0 | connectivity_plus, mobile_scanner, package_info_plus, sqflite_darwin |

`path_provider_android` and `path_provider_foundation` declare no native build in
this plugin list. Flutter's own Android minimum is 24. API 24 and iOS 15.0
therefore cover the declared minimums. SDK 37 is a compile-time requirement
of `flutter_local_notifications`. Its Java 17 desugaring dependency is
`desugar_jdk_libs:2.1.4`. The Android target SDK follows Flutter.
Builds on the minimum devices remain a separate verification step.

## 2. Require release credentials only for release tasks

Gradle configures all build types even for a debug invocation. Attaching the
missing-key failure to `preReleaseBuild` lets IDE sync, debug and profile tasks
work without distribution credentials. The signing configuration prefers
environment variables per field, then the ignored `app/android/key.properties`.
An explicit local opt-in allows debug signing if credentials are incomplete.
CI disables that fallback. Invalid supplied key files or passwords fail during signing.

Android dependency metadata is excluded from both APK and bundle with
`dependenciesInfo`. This controls the Android packaging metadata only.
The container release still includes an SBOM.

## 3. Defer R8 optimization until device coverage exists

Release builds disable both code minification and resource shrinking.
This increases download size and leaves Java and Kotlin names readable.
Before enabling shrinking, compare size and test scanner, PDF rendering,
biometric prompts, background notifications and notification resources in a
signed release. Use plugin consumer rules and add narrow rules for reproduced
failures. Dart AOT compilation remains enabled.

## 4. Keep Apple signing scoped to Runner

The project deployment target and Podfile agree on iOS 15.0. Flutter's
pod helper integrates CocoaPods alongside Swift Package Manager. Only the
three Runner configurations reference the entitlements file. Development
uses the APNs sandbox. The release job changes the entitlement in its
ephemeral checkout and configures manual signing only for Runner Release.
The profile UUID and team go into a temporary export plist.

The export methods are `app-store-connect` (App Store) and `release-testing`
(ad hoc), the current Xcode spellings. An unsigned archive permits inspection
without an Apple distribution identity. An invalid complete signing setup
fails instead of silently publishing an unsigned replacement.

## 5. Promote the scanned image

Buildx pushes one multi-platform index by digest. Each platform gets a Trivy
scan of that index. The publication job adds version tags to the same digest
after both scans and the app jobs succeed. No second build can change the
layers between scanning and tagging. A failed run can leave an untagged
manifest in GHCR. See the [CI reference](ci.md) for retry constraints.
