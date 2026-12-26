import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/app/language_bootstrap.dart';
import 'package:paperdeck/core/i18n/app_language.dart';
import 'package:paperdeck/core/i18n/platform_locale.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlatform implements PlatformLocale {
  _FakePlatform(this.value);

  String? value;
  final writes = <String?>[];

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String? language) async {
    writes.add(language);
    value = language ?? '';
  }
}

void main() {
  group('resolution', () {
    test('device languages other than German and English fall back to English', () {
      expect(appLanguage(null, const [Locale('fr', 'FR')]), 'en');
      expect(appLanguage(null, const [Locale('ja'), Locale('es')]), 'en');
      expect(appLanguage(null, const []), 'en');
    });

    test('German variants resolve to German, the first known preference wins', () {
      expect(appLanguage(null, const [Locale('de', 'AT')]), 'de');
      expect(appLanguage(null, const [Locale('fr'), Locale('de', 'CH')]), 'de');
      expect(appLanguage(null, const [Locale('en', 'GB'), Locale('de')]), 'en');
    });

    test('the explicit setting overrides the device', () {
      expect(appLanguage('en', const [Locale('de', 'DE')]), 'en');
      expect(appLanguage('de', const [Locale('fr')]), 'de');
    });
  });

  group('sync with the system per-app language', () {
    late SharedPreferences prefs;
    String? setting;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      setting = null;
    });

    Future<void> sync(_FakePlatform platform) => syncPlatformLocale(
      platform: platform,
      prefs: prefs,
      setting: () => setting,
      adopt: (language) async => setting = language,
    );

    test('hands an existing in-app choice to the system', () async {
      setting = 'de';
      final platform = _FakePlatform('');
      await sync(platform);
      expect(platform.writes, ['de']);
      expect(setting, 'de');
    });

    test('adopts a system choice that differs from the setting', () async {
      setting = 'de';
      final platform = _FakePlatform('en-US');
      await sync(platform);
      expect(setting, 'en');
      expect(platform.writes, isEmpty);
    });

    test('follows later changes on both sides, including "System"', () async {
      final platform = _FakePlatform('');
      await sync(platform);
      expect(platform.writes, isEmpty);

      setting = 'en'; // Chosen in the app.
      await sync(platform);
      expect(platform.value, 'en');

      platform.value = 'de-AT'; // Changed in the system settings.
      await sync(platform);
      expect(setting, 'de');

      platform.value = ''; // Reset in the system settings.
      await sync(platform);
      expect(setting, isNull);

      setting = 'de';
      await sync(platform);
      setting = null; // Reset in the app.
      await sync(platform);
      expect(platform.value, '');
      expect(platform.writes, ['en', 'de', null]);
    });

    test('does nothing without a system setting', () async {
      setting = 'de';
      final platform = _FakePlatform(null);
      await sync(platform);
      expect(platform.writes, isEmpty);
      expect(setting, 'de');
    });
  });

  testWidgets('the bootstrap adopts the system language and writes in-app changes back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final platform = _FakePlatform('de');
    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        platformLocaleProvider.overrideWithValue(platform),
      ],
    );
    container.listen(languageBootstrapProvider, (_, _) {});
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).localeCode, 'de');

    await container.read(appSettingsProvider.notifier).update((s) => s.copyWith(localeCode: 'en'));
    await tester.pumpAndSettle();
    expect(platform.value, 'en');
    expect(container.read(appLanguageProvider), 'en');
  });

  test('the channel is only used on Android', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final calls = <MethodCall>[];
    const channel = MethodChannel('paperdeck/locale');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'get' ? 'de' : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const platform = ChannelPlatformLocale();

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(await platform.read(), isNull);
    expect(calls, isEmpty);

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await platform.read(), 'de');
    await platform.write(null);
    expect(calls.last.method, 'set');
    expect(calls.last.arguments, '');
  });
}
