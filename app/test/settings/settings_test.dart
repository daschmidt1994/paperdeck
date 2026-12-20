import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/account_store.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/document_query.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/scan_mode.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/core/widgets/common.dart';
import 'package:paperdeck/features/push/push_settings_card.dart';
import 'package:paperdeck/features/settings/settings_screen.dart';
import 'package:paperdeck/features/sync/offline_storage.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  late AccountStore store;
  late ProviderContainer container;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = AccountStore(MemorySecureKeyValue());
    await store.save(
      const ServerAccount(
        id: 'a',
        baseUrl: 'https://test.example',
        username: 'Sam',
        displayName: 'Home server',
        apiVersion: 10,
        serverVersion: '3.6.2',
        headerNames: ['X-Test'],
        pinnedCertSha256: 'abcd',
        hasCustomCa: true,
      ),
      secrets: const AccountSecrets(token: 'token', headers: {'X-Test': 'original'}, caPem: 'test ca'),
    );
    await store.save(
      const ServerAccount(id: 'b', baseUrl: 'https://other.example', username: 'Alex', displayName: 'Office'),
      secrets: const AccountSecrets(token: 'other'),
    );
    container = ProviderContainer(
      overrides: [
        accountStoreProvider.overrideWithValue(store),
        sharedPreferencesProvider.overrideWithValue(prefs),
        storageUsageProvider.overrideWith((ref) async => 2048),
      ],
    );
    await container.read(sessionProvider.future);
  });
  tearDown(() => container.dispose());

  test('all preferences round trip and system language removes the locale override', () async {
    const settings = AppSettings(
      themeMode: ThemeMode.dark,
      localeCode: 'de',
      viewMode: DocumentViewMode.grid,
      sortField: SortField.title,
      sortReverse: false,
      autoSyncOnStart: false,
      syncIntervalMinutes: 0,
      offlineEnabled: true,
      offlineAutoDownload: true,
      offlineWifiOnly: false,
      biometricLock: true,
      screenshotProtection: true,
      removeInboxTagsOnSave: true,
      uploadOpenEditor: false,
      scanAsPdf: false,
      scanMode: ScanMode.blackWhite,
      scanTrimBorders: false,
      showDashboardInbox: false,
      showDashboardTypes: false,
      showDashboardViews: false,
      showDashboardStorage: false,
    );
    await settings.save(prefs);
    await prefs.reload();
    final s = AppSettings.load(prefs);
    expect(s.themeMode, ThemeMode.dark);
    expect(s.localeCode, 'de');
    expect(s.viewMode, DocumentViewMode.grid);
    expect(s.sortField, SortField.title);
    expect(s.syncIntervalMinutes, 0);
    expect(s.scanMode, ScanMode.blackWhite);
    expect([
      s.sortReverse,
      s.autoSyncOnStart,
      s.offlineWifiOnly,
      s.uploadOpenEditor,
      s.scanAsPdf,
      s.scanTrimBorders,
      s.showDashboardInbox,
      s.showDashboardTypes,
      s.showDashboardViews,
      s.showDashboardStorage,
    ], everyElement(isFalse));
    expect([
      s.offlineEnabled,
      s.offlineAutoDownload,
      s.biometricLock,
      s.screenshotProtection,
      s.removeInboxTagsOnSave,
    ], everyElement(isTrue));
    await s.copyWith(localeCode: null).save(prefs);
    expect(AppSettings.load(prefs).localeCode, isNull);
  });

  Future<void> render(WidgetTester tester, {String language = 'en'}) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          locale: Locale(language),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final finder = find.text(text);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('collapsed cards render and preferences persist', (tester) async {
    await render(tester);
    for (final title in ['Account', 'Appearance', 'Scanner & upload', 'Sync & storage', 'Security', 'Help & info']) {
      expect(find.widgetWithText(ExpandableSectionCard, title), findsOneWidget);
    }
    expect(find.byType(PushSettingsCard), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Log out'), findsOneWidget);
    expect(find.text('Scan as PDF'), findsNothing);
    await tap(tester, 'Scanner & upload');
    await tap(tester, 'Scan as PDF');
    await tap(tester, 'Default image mode');
    await tap(tester, 'Color');
    await tap(tester, 'Trim edges automatically');
    await tap(tester, 'Appearance');
    await tap(tester, 'Theme');
    await tap(tester, 'Dark');
    await tap(tester, 'Saved views');
    await tap(tester, 'Sync & storage');
    expect(find.text('2.0 KB'), findsOneWidget);
    await tap(tester, 'Enable offline storage');
    await tap(tester, 'Automatic downloads');
    await tap(tester, 'Security');
    await tap(tester, 'Screenshot protection');
    await prefs.reload();
    final s = AppSettings.load(prefs);
    expect(s.scanAsPdf, false);
    expect(s.scanMode, ScanMode.color);
    expect(s.scanTrimBorders, false);
    expect(s.themeMode, ThemeMode.dark);
    expect(s.showDashboardViews, false);
    expect(s.offlineEnabled, true);
    expect(s.offlineAutoDownload, true);
    expect(s.screenshotProtection, true);
  });

  testWidgets('German settings confirm logout and reopen setup without exposing secrets', (tester) async {
    await render(tester, language: 'de');
    expect(find.text('Einstellungen'), findsOneWidget);
    expect(find.text('Synchronisierung & Speicher'), findsOneWidget);
    await tap(tester, 'Abmelden');
    expect(find.text('Abmelden?'), findsOneWidget);
    expect(find.textContaining('Home server (Sam)'), findsOneWidget);
    await tap(tester, 'Abbrechen');
    expect(container.read(activeAccountProvider).id, 'a');
    await tap(tester, 'Konto');
    await tap(tester, 'Einrichtung wiederholen');
    expect(find.text('https://test.example'), findsOneWidget);
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('original'), findsNothing);
    expect(find.text('token'), findsNothing);
  });

  testWidgets('rename, change a masked header, forget trust and switch active client', (tester) async {
    await render(tester);
    await tap(tester, 'Account');
    expect(find.textContaining('Paperless-ngx 3.6.2 · API 10'), findsOneWidget);
    expect(find.text('AB:CD'), findsOneWidget);
    expect(find.text('original'), findsNothing);
    await tap(tester, 'Rename instance');
    await tester.enterText(find.byType(TextFormField), 'Archive');
    await tap(tester, 'Save');
    expect((await store.accounts()).first.label, 'Archive');
    await tap(tester, 'Custom headers');
    expect(tester.widget<TextField>(find.byType(TextField).last).obscureText, true);
    await tester.enterText(find.byType(TextFormField).last, 'updated');
    await tap(tester, 'Save');
    final secrets = await store.secrets('a');
    expect(secrets!.headers, {'X-Test': 'updated'});
    expect(secrets.token, 'token');
    expect(secrets.caPem, 'test ca');
    expect(container.read(clientProvider).dio.options.headers['X-Test'], 'updated');
    await tap(tester, 'Forget');
    await tester.tap(find.widgetWithText(FilledButton, 'Forget'));
    await tester.pumpAndSettle();
    expect((await store.accounts()).first.pinnedCertSha256, isNull);
    await tap(tester, 'Instances');
    await tap(tester, 'Office');
    expect(container.read(activeAccountProvider).id, 'b');
    expect(container.read(clientProvider).token, 'other');
  });
}
