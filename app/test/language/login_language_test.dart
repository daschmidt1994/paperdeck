import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/app/app.dart';
import 'package:paperdeck/core/i18n/app_language.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/features/onboarding/login_screen.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The login screen with the locale handling of [PaperdeckApp].
class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final code = ref.watch(appSettingsProvider).localeCode;
    return MaterialApp(
      locale: code == null ? null : Locale(code),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      localeListResolutionCallback: (locales, _) => Locale(appLanguage(null, locales)),
      home: const LoginScreen(),
    );
  }
}

void main() {
  testWidgets('a French device gets English and the language can be switched before sign-in', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    // A phone, tall enough that the whole form is built.
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)], child: const _Host()),
    );
    await tester.pumpAndSettle();
    final en = lookupAppLocalizations(const Locale('en'));
    final de = lookupAppLocalizations(const Locale('de'));
    expect(find.text(en.loginConnect), findsOneWidget);

    await tester.tap(find.text('Language: System default'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deutsch'));
    await tester.pumpAndSettle();
    expect(find.text(de.loginConnect), findsOneWidget);
    expect(prefs.getString('localeCode'), 'de');

    await tester.tap(find.text('Sprache: Deutsch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text(en.loginConnect), findsOneWidget);

    await tester.tap(find.text('Language: English'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.settingsSystem));
    await tester.pumpAndSettle();
    expect(prefs.getString('localeCode'), isNull);
    expect(find.text(en.loginConnect), findsOneWidget);
  });
}
