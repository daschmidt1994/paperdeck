import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/accounts/session.dart';
import '../core/i18n/app_language.dart';
import '../core/storage/app_settings.dart';
import '../core/theme/app_theme.dart';
import '../features/documents_provider/picker_roots.dart';
import '../features/pick/pick_bridge.dart';
import '../features/upload/share_intake.dart';
import '../features/upload/upload_banner.dart';
import '../l10n/gen/app_localizations.dart';
import '../features/push/hosted/hosted_bootstrap.dart';
import '../features/push/push_bootstrap.dart';
import '../features/security/app_lock.dart';
import '../features/updates/update_bootstrap.dart';
import '../features/widget/widget_launch.dart';
import '../features/widget/widget_sync.dart';
import 'language_bootstrap.dart';
import 'router.dart';

class PaperdeckApp extends ConsumerWidget {
  const PaperdeckApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final router = ref.watch(routerProvider);
    // The pick screen is a short visit from another app: none of the background wiring of the normal app, which
    // would also run a second time next to an open Paperdeck.
    final picking = ref.watch(pickRequestProvider) != null;
    if (!picking) {
      ref.watch(
        pushBootstrapProvider,
      ); // Install tap handlers once, after the router exists.
      ref.watch(hostedBootstrapProvider); // "Paperdeck Push": reminder sync, cleanup after logout.
      ref.watch(updateBootstrapProvider); // Cleanup + throttled update check (Android).
      ref.watch(widgetSyncProvider); // Keep the home-screen widget in step with statistics/inbox (Android).
      ref.watch(widgetLaunchProvider); // Widget taps: scan, upload, inbox, document.
      ref.watch(shareIntakeProvider); // Files shared from other apps (Android share target).
      ref.watch(languageBootstrapProvider); // System per-app language and notification channel names.
    }
    // Also while picking: signing in there adds an account to Android's file picker.
    ref.watch(pickerRootsProvider);
    final session = ref.watch(sessionProvider);
    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: settings.themeMode,
      locale: settings.localeCode == null ? null : Locale(settings.localeCode!),
      supportedLocales: AppLocalizations.supportedLocales,
      // The default would fall back to the first supported locale, which is German.
      localeListResolutionCallback: (locales, _) => Locale(appLanguage(null, locales)),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: router,
      builder: (context, child) {
        // Hold the first frame until the stored session is loaded to avoid a login-screen flash.
        if (session.isLoading && !session.hasValue) {
          return const ColoredBox(
            color: Colors.transparent,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return AppLock(
          enabled: settings.biometricLock,
          protectScreen: settings.screenshotProtection,
          covered: ref.read(appLockCoverProvider),
          child: Column(
            children: [
              Expanded(child: child ?? const SizedBox.shrink()),
              if (!picking && (session.value?.isLoggedIn ?? false)) const UploadBanner(),
            ],
          ),
        );
      },
    );
  }
}
