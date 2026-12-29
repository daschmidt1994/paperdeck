import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/distribution.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/features/updates/release_info.dart';
import 'package:paperdeck/features/updates/update_banner.dart';
import 'package:paperdeck/features/updates/update_bootstrap.dart';
import 'package:paperdeck/features/updates/update_notification.dart';
import 'package:paperdeck/features/updates/update_service.dart';
import 'package:paperdeck/features/updates/update_settings_rows.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CountingSource implements ReleaseSource {
  int calls = 0;

  @override
  Future<Map<String, dynamic>?> latestRelease() async {
    calls++;
    return {'tag_name': 'v9.0.0', 'body': '- New'};
  }
}

class RecordingNotifications implements UpdateNotifications {
  int calls = 0;

  @override
  Future<bool> canNotify() async => ++calls > 0;

  @override
  Future<void> show(ReleaseInfo release) async => calls++;

  @override
  Future<void> clear() async => calls++;
}

void main() {
  test('either the define or the flavor makes a Play build', () {
    expect(distributionFrom('github', null), Distribution.github);
    expect(distributionFrom('github', 'github'), Distribution.github);
    expect(distributionFrom('play', 'play'), Distribution.play);
    expect(distributionFrom('play', null), Distribution.play);
    expect(distributionFrom('github', 'play'), Distribution.play);
    expect(buildDistribution, Distribution.github, reason: 'default for local builds');
  });

  test('either the define or the flavor makes a dev build, but play always wins', () {
    expect(distributionFrom('dev', 'dev'), Distribution.dev);
    expect(distributionFrom('dev', null), Distribution.dev);
    expect(distributionFrom('github', 'dev'), Distribution.dev);
    expect(distributionFrom('dev', 'play'), Distribution.play);
    expect(distributionFrom('play', 'dev'), Distribution.play);
  });

  Future<(CountingSource, RecordingNotifications, ProviderContainer)> pump(
    WidgetTester tester,
    Distribution distribution,
  ) async {
    // A newer release already stored, as after switching from the GitHub APK.
    SharedPreferences.setMockInitialValues({'updatesLatestRelease': '{"tag_name":"v9.0.0","body":"- New"}'});
    final prefs = await SharedPreferences.getInstance();
    final source = CountingSource();
    final notifications = RecordingNotifications();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          distributionProvider.overrideWithValue(distribution),
          releaseSourceProvider.overrideWithValue(source),
          updateNotificationsProvider.overrideWithValue(notifications),
          currentVersionProvider.overrideWith((ref) => Version.tryParse('0.1.0')),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) =>
                  Column(children: [const UpdateBanner(), ...updateSettingsRows(context, ref)]),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (source, notifications, ProviderScope.containerOf(tester.element(find.byType(Scaffold))));
  }

  testWidgets('Play build has no updater UI, never checks GitHub and never notifies', (tester) async {
    final (source, notifications, container) = await pump(tester, Distribution.play);
    container.read(updateBootstrapProvider);
    await container.read(updateControllerProvider.notifier).notifyIfNew();
    await tester.pumpAndSettle();
    expect(container.read(updatesSupportedProvider), isFalse);
    expect(container.read(availableUpdateProvider), isNull);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(ListTile), findsNothing);
    expect(find.byIcon(Icons.system_update), findsNothing);
    expect(source.calls, 0);
    expect(notifications.calls, 0);
  });

  testWidgets('Dev build has no updater: a GitHub release would install the regular app next to it', (tester) async {
    final (source, notifications, container) = await pump(tester, Distribution.dev);
    container.read(updateBootstrapProvider);
    await container.read(updateControllerProvider.notifier).notifyIfNew();
    await tester.pumpAndSettle();
    expect(container.read(updatesSupportedProvider), isFalse);
    expect(container.read(availableUpdateProvider), isNull);
    expect(find.byIcon(Icons.system_update), findsNothing);
    expect(source.calls, 0);
    expect(notifications.calls, 0);
  });

  testWidgets('GitHub build keeps the updater', (tester) async {
    final (_, _, container) = await pump(tester, Distribution.github);
    expect(container.read(updatesSupportedProvider), isTrue);
    expect(find.byIcon(Icons.system_update), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);
  });
}
