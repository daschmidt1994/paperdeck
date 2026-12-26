import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../storage/app_settings.dart';

/// The language the app speaks: the explicit [setting], else the first of the [device] languages that is German or
/// English. Every other device language gets English. Also used outside of the widget tree and in background isolates,
/// so that notifications and the UI always agree.
String appLanguage(String? setting, [List<Locale>? device]) {
  if (setting != null) return setting == 'de' ? 'de' : 'en';
  for (final locale in device ?? PlatformDispatcher.instance.locales) {
    if (locale.languageCode == 'de' || locale.languageCode == 'en') return locale.languageCode;
  }
  return 'en';
}

/// The preferred languages of the device; invalidated when they change.
final deviceLocalesProvider = Provider<List<Locale>>((_) => PlatformDispatcher.instance.locales);

final appLanguageProvider = Provider<String>(
  (ref) => appLanguage(ref.watch(appSettingsProvider.select((s) => s.localeCode)), ref.watch(deviceLocalesProvider)),
);
