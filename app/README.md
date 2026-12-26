# Paperdeck mobile app

Flutter 3.50.3 stable includes Dart 3.14.3. Use Android SDK platform 37.0,
Build Tools 37.0.0 and Java 17 for Android. For iOS use macOS, Xcode with the iOS SDK
and CocoaPods. The minimum devices are Android API 24 and iOS 15.

From this directory, prepare a clean checkout and run the checks.

```sh
flutter pub get
dart run tool/merge_arb.dart
flutter gen-l10n
flutter analyze
flutter test
```

Translation sources live in paired `lib/l10n/parts/<feature>.en.json` and
`.de.json` files. Keep ICU argument metadata in English. Regenerate after each
change and include the merged ARB files in the commit. Generated Dart files are ignored.

Use `flutter devices` and `flutter run -d DEVICE_ID` (Android: add `--flavor github`) with a simulator, emulator or
connected device. A physical iPhone needs a development team. For Android,
`flutter build apk --debug --flavor github` needs no release credentials. A debug install and
a distribution install use different keys. Keep separate test devices or back
up local data before replacing an installation.

The optional read-only checks in `test/live` use `PAPERLESS_TEST_URL` and
`PAPERLESS_TEST_TOKEN` from the environment. Keep real credentials out of
source, command history and test output. CI skips these checks by default.

See the [architecture](../docs/dev/app-architecture.md), [signing and distribution guide](../README.md#eigene-builds)
and [CI reference](../docs/dev/ci.md).
