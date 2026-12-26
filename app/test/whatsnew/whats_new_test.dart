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

  testWidgets('the bundled changelog has notes for the version in pubspec.yaml', (tester) async {
    final version = RegExp(r'^version: ([^+\s]+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())![1]!;
    final bundled = await tester.runAsync(() => File(changelogAsset).readAsString());
    expect(bundled, File('../CHANGELOG.md').readAsStringSync());
    expect(changelogSection(bundled!, version), isNotNull);
  });

  Future<SharedPreferences> start(WidgetTester tester, Map<String, Object> stored, {bool updated = false}) async {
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
          changelogProvider.overrideWith((ref) => log),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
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
}
