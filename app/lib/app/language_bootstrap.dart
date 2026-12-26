import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/i18n/app_language.dart';
import '../core/i18n/platform_locale.dart';
import '../core/storage/app_settings.dart';
import '../features/push/push_notifications.dart';
import '../l10n/gen/app_localizations.dart';

final platformLocaleProvider = Provider<PlatformLocale>((_) => const ChannelPlatformLocale());

/// Keeps the system's per-app language and the names of the notification channels in step with the app language.
final languageBootstrapProvider = Provider<void>((ref) {
  var queue = Future<void>.value();
  // One sync at a time: adopting a language triggers the next one.
  void sync() {
    queue = queue.then((_) async {
      if (!ref.mounted) return;
      try {
        await syncPlatformLocale(
          platform: ref.read(platformLocaleProvider),
          prefs: ref.read(sharedPreferencesProvider),
          setting: () => ref.read(appSettingsProvider).localeCode,
          adopt: (language) => ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(localeCode: language)),
        );
      } catch (_) {
        return; // The in-app setting works without the system's; the next change or resume tries again.
      }
    });
  }

  final observer = _LocaleObserver(
    onLocales: () {
      ref.invalidate(deviceLocalesProvider);
      sync();
    },
    onResume: sync,
  );
  WidgetsBinding.instance.addObserver(observer);
  ref.onDispose(() => WidgetsBinding.instance.removeObserver(observer));

  ref.listen(appSettingsProvider.select((s) => s.localeCode), (_, _) => sync(), fireImmediately: true);
  ref.listen(appLanguageProvider, (_, language) {
    unawaited(renameNotificationChannels(lookupAppLocalizations(Locale(language))).catchError((Object _) {}));
  });
});

class _LocaleObserver with WidgetsBindingObserver {
  _LocaleObserver({required this.onLocales, required this.onResume});

  final VoidCallback onLocales;
  final VoidCallback onResume;

  @override
  void didChangeLocales(List<Locale>? locales) => onLocales();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}
