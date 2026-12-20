# README screenshots

The images in `docs/screenshots/{dark,light}/` are generated, not taken on a device. `app/test/screenshots/screenshots_test.dart`
pumps the real app (router, shell and screens) against a fake Paperless-ngx server and a fake push server. All data is
synthetic and lives in `app/test/screenshots/demo_data.dart`: made-up documents, correspondents and tags, the
RFC 2606 host `paperless.example.com`, and thumbnails drawn with the `image` package.

```sh
cd app
PAPERDECK_SCREENSHOTS=1 flutter test test/screenshots --update-goldens
```

Without `PAPERDECK_SCREENSHOTS` every test is skipped, so normal `flutter test` runs and CI are not affected.
`--update-goldens` is accepted for convention only; the test writes the PNGs itself because `matchesGoldenFile` always
captures at pixel ratio 1.0.

- Frame: 412 x 915 dp at device pixel ratio 2.625 (about 1080 x 2400 px), German locale, light and dark theme. The
  status bar area stays empty.
- Fonts: Flutter tests use the Ahem box font. The test loads Roboto (Regular, Medium, Bold) and the Material icon
  font from `$FLUTTER_ROOT/bin/cache/artifacts/material_fonts/`. Without `FLUTTER_ROOT` it derives the SDK path from
  the test runner executable.
- Screens: `01-dashboard`, `02-documents`, `03-quick-edit`, `04-labels`, `05-inbox`, `06-notifications`,
  `07-add-document`, `08-settings`. The document detail view is not included because it embeds the native PDF viewer.
- Add a screen by adding a `testWidgets` block in the loop at the end of the test file and calling `_shot`.
  Look at every PNG afterwards: the fake data has to look plausible and nothing may be clipped or rendered in boxes.
  Keep each file below about 600 KB.
