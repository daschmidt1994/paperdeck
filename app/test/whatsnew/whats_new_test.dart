import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/features/whatsnew/changelog.dart';
import 'package:paperdeck/features/whatsnew/whats_new.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const log = '''
# Changelog

## [Unreleased]

## [0.1.15] - 2026-12-27

### Added

- Fifteen

## [0.1.14] - 2026-12-24

- Fourteen

[0.1.14]: https://example.com
''';

const germanLog = '''
## [0.1.15] - 2026-12-27

### Hinzugefügt

- Fünfzehn
''';

/// Version headings of a changelog, each with whether its section has any content.
Map<String, bool> versionSections(String changelog) => {
  for (final match in RegExp(r'^## \[(\d[^\]]*)\].*$', multiLine: true).allMatches(changelog))
    match[0]!.trimRight(): changelogSection(changelog, match[1]!) != null,
};

void main() {
  test('extracts exactly the section of one version', () {
    expect(changelogSection(log, '0.1.15'), '### Added\n\n- Fifteen');
    expect(changelogSection(log.replaceAll('\n', '\r\n'), '0.1.14'), '- Fourteen');
    expect(changelogSection(log, '0.1.1'), isNull);
    expect(changelogSection(log, 'Unreleased'), isNull, reason: 'empty section');
  });

  test('shows after upgrades only', () {
    WhatsNewAction action(String? seen, {bool updated = false}) =>
        whatsNewAction(seen: seen, current: '0.1.15', updatedInstall: updated);
    expect(action(null), WhatsNewAction.remember, reason: 'fresh install');
    expect(action(null, updated: true), WhatsNewAction.show, reason: 'update from a version without the key');
    expect(action('0.1.14'), WhatsNewAction.show);
    expect(action('0.1.15', updated: true), WhatsNewAction.nothing);
    expect(action('0.1.16'), WhatsNewAction.remember, reason: 'downgrade');
  });

  testWidgets('both bundled changelogs have notes for the version in pubspec.yaml', (tester) async {
    final version = RegExp(r'^version: ([^+\s]+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())![1]!;
    for (final (asset, source) in [
      (changelogAsset, '../CHANGELOG.md'),
      (germanChangelogAsset, '../CHANGELOG.de.md'),
    ]) {
      final bundled = await tester.runAsync(() => File(asset).readAsString());
      expect(bundled, File(source).readAsStringSync());
      expect(changelogSection(bundled!, version), isNotNull, reason: source);
    }
  });

  test('every released version in CHANGELOG.md is translated in CHANGELOG.de.md', () {
    final english = versionSections(File('../CHANGELOG.md').readAsStringSync());
    final german = versionSections(File('../CHANGELOG.de.md').readAsStringSync());
    expect(english, isNotEmpty);
    final missing = [
      for (final MapEntry(key: heading, value: hasNotes) in english.entries)
        if (german[heading] == null || (hasNotes && !german[heading]!)) heading,
    ];
    expect(missing, isEmpty, reason: 'add these sections, with the same date, to CHANGELOG.de.md');
  });

  Future<SharedPreferences> start(
    WidgetTester tester,
    Map<String, Object> stored, {
    bool updated = false,
    String language = 'en',
    String german = germanLog,
  }) async {
    SharedPreferences.setMockInitialValues(stored);
    final prefs = await SharedPreferences.getInstance();
    final installed = DateTime(2026);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appPackageProvider.overrideWith(
            (ref) => PackageInfo(
              appName: 'Paperdeck',
              packageName: 'at.daschmidt.paperdeck',
              version: '0.1.15',
              buildNumber: '16',
              installTime: installed,
              updateTime: updated ? installed.add(const Duration(days: 1)) : installed,
            ),
          ),
          changelogProvider.overrideWith((ref, asset) => asset == germanChangelogAsset ? german : log),
        ],
        child: MaterialApp(
          locale: Locale(language),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Column(
                children: [
                  TextButton(onPressed: () => showWhatsNewIfUpdated(context, ref), child: const Text('start')),
                  ...whatsNewSettingsRows(context, ref),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    return prefs;
  }

  testWidgets('fresh install shows nothing and remembers the version', (tester) async {
    final prefs = await start(tester, {});
    expect(find.text("What's new in 0.1.15"), findsOneWidget, reason: 'only the settings row');
    expect(find.text('Got it'), findsNothing);
    expect(prefs.getString(whatsNewSeenKey), '0.1.15');
  });

  testWidgets('an upgrade shows the notes once; settings opens them again', (tester) async {
    await start(tester, {whatsNewSeenKey: '0.1.14'});
    expect(find.textContaining('Fifteen', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    expect(find.text('Got it'), findsNothing);
    await tester.tap(find.text("What's new"));
    await tester.pumpAndSettle();
    expect(find.text('Got it'), findsOneWidget);
  });

  testWidgets('same version shows nothing', (tester) async {
    await start(tester, {whatsNewSeenKey: '0.1.15'}, updated: true);
    expect(find.text('Got it'), findsNothing);
  });

  testWidgets('first update to a version with this feature shows the notes', (tester) async {
    await start(tester, {}, updated: true);
    expect(find.text('Got it'), findsOneWidget);
  });

  testWidgets('a German app shows the German notes, also from settings', (tester) async {
    await start(tester, {whatsNewSeenKey: '0.1.14'}, language: 'de');
    expect(find.textContaining('Fünfzehn', findRichText: true), findsOneWidget);
    expect(find.textContaining('Fifteen', findRichText: true), findsNothing);
    await tester.tap(find.text('Verstanden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Was ist neu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Fünfzehn', findRichText: true), findsOneWidget);
  });

  testWidgets('falls back to English when the German changelog lacks the version', (tester) async {
    await start(
      tester,
      {whatsNewSeenKey: '0.1.14'},
      language: 'de',
      german: '## [0.1.14] - 2026-12-24\n\n- Vierzehn\n',
    );
    expect(find.textContaining('Fifteen', findRichText: true), findsOneWidget);
    expect(find.textContaining('Vierzehn', findRichText: true), findsNothing);
    expect(find.text('Verstanden'), findsOneWidget);
  });
}
