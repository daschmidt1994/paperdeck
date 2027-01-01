import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/account_store.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/features/documents_provider/picker_roots.dart';
import 'package:paperdeck/features/settings/settings_screen.dart';
import 'package:paperdeck/features/sync/offline_storage.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late AccountStore store;

  /// The stored values at the moment the picker was told: (app lock, shown in the picker).
  late List<(bool?, bool?)> notified;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = AccountStore(MemorySecureKeyValue());
    await store.save(
      const ServerAccount(id: 'a', baseUrl: 'https://paperless.example.com', username: 'test'),
      secrets: const AccountSecrets(token: 'token'),
    );
    notified = [];
    container = ProviderContainer(
      overrides: [
        accountStoreProvider.overrideWithValue(store),
        sharedPreferencesProvider.overrideWithValue(prefs),
        storageUsageProvider.overrideWith((ref) async => 0),
        pickerRootsChangedProvider.overrideWithValue(
          () async => notified.add((prefs.getBool('biometricLock'), prefs.getBool('showInFilePicker'))),
        ),
      ],
    );
    container.listen(pickerRootsProvider, (_, _) {}); // The app watches it for its whole life.
    await container.read(sessionProvider.future);
  });
  tearDown(() => container.dispose());

  Future<void> openSecurity(WidgetTester tester, {String language = 'en'}) async {
    tester.view.physicalSize = const Size(375, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: Locale(language),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.text(language == 'de' ? 'Sicherheit' : 'Security');
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
  }

  testWidgets('the switch is on by default, is stored and updates the picker', (tester) async {
    await openSecurity(tester);
    final setting = find.widgetWithText(SwitchListTile, 'Show in Android file picker');
    expect(tester.widget<SwitchListTile>(setting).value, isTrue);
    await tester.ensureVisible(setting);
    await tester.pumpAndSettle();
    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(setting).value, isFalse);
    expect(AppSettings.load(prefs).showInFilePicker, isFalse);
    expect(notified, [(false, false)]);
  });

  testWidgets('with the app lock on it says that access is paused', (tester) async {
    await container.read(appSettingsProvider.notifier).update((s) => s.copyWith(biometricLock: true));
    await openSecurity(tester, language: 'de');
    expect(find.text('In der Android-Dateiauswahl anzeigen'), findsOneWidget);
    expect(find.textContaining('Pausiert'), findsOneWidget);
  });

  testWidgets('there is no such setting on iOS', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await openSecurity(tester);
      expect(find.text('Screenshot protection'), findsOneWidget);
      expect(find.text('Show in Android file picker'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('the picker hears about the lock and account changes only after they are stored', () async {
    final settings = container.read(appSettingsProvider.notifier);
    await settings.update((s) => s.copyWith(biometricLock: true));
    await pumpEventQueue();
    expect(notified, [(true, true)]);

    await settings.update((s) => s.copyWith(sortReverse: false));
    await pumpEventQueue();
    expect(notified, hasLength(1), reason: 'unrelated setting');

    await container
        .read(sessionProvider.notifier)
        .updateAccount(
          const ServerAccount(id: 'a', baseUrl: 'https://paperless.example.com', username: 'test', displayName: 'Home'),
        );
    await pumpEventQueue();
    expect(notified, hasLength(2));
  });
}
