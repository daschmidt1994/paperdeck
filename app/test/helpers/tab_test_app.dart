import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adapter.dart';

class _Cache extends Mock implements CacheDb {}

Future<ProviderContainer> pumpTab(WidgetTester tester, FakeAdapter adapter, Widget tab, {String locale = 'en'}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final cache = _Cache();
  final entries = <(String, String), CachedValue>{};
  when(() => cache.put(any(), any(), any())).thenAnswer((call) async {
    final args = call.positionalArguments;
    entries[(args[0] as String, args[1] as String)] = CachedValue(args[2], DateTime.now());
  });
  when(() => cache.get(any(), any())).thenAnswer((call) async {
    final args = call.positionalArguments;
    return entries[(args[0], args[1])];
  });
  final dio = fakeDio(adapter);
  final client = PaperlessClient(baseUrl: dio.options.baseUrl, token: '', dio: dio);
  addTearDown(client.close);
  final container = ProviderContainer.test(
    retry: (_, _) => null,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      cacheDbProvider.overrideWithValue(cache),
      clientProvider.overrideWithValue(client),
      activeAccountProvider.overrideWithValue(ServerAccount(id: 'test', baseUrl: client.baseUrl, username: 'test')),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.dark(),
        home: Scaffold(body: tab),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}
