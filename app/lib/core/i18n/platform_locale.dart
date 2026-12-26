import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The per-app language of the operating system (Android 13+: Settings › Apps › Paperdeck › Language).
abstract class PlatformLocale {
  /// Language tags chosen for this app, '' for "follow the system", null where the platform has no such setting.
  Future<String?> read();

  /// [language] null = follow the system.
  Future<void> write(String? language);
}

/// Backed by `LocaleManager` in `MainActivity`. iOS needs nothing: its per-app language shows up as the device
/// language of the app.
class ChannelPlatformLocale implements PlatformLocale {
  const ChannelPlatformLocale();

  static const _channel = MethodChannel('paperdeck/locale');

  @override
  Future<String?> read() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await _channel.invokeMethod<String>('get');
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> write(String? language) => _channel.invokeMethod<void>('set', language ?? '');
}

/// The system value seen or written by the last sync; tells a change in the system settings from one in the app.
const platformLocaleKey = 'platformLocale';

/// Brings the in-app setting and the system's per-app language in line. A change made in the system settings since the
/// last call is adopted by the app; otherwise the app setting is handed to the system.
Future<void> syncPlatformLocale({
  required PlatformLocale platform,
  required SharedPreferences prefs,
  required String? Function() setting,
  required Future<void> Function(String? language) adopt,
}) async {
  final tags = await platform.read();
  if (tags == null) return;
  final system = tags.isEmpty ? '' : (tags.split(RegExp('[-_,]')).first == 'de' ? 'de' : 'en');
  final stored = setting() ?? '';
  if (system != (prefs.getString(platformLocaleKey) ?? '')) {
    await prefs.setString(platformLocaleKey, system);
    if (system != stored) await adopt(system.isEmpty ? null : system);
  } else if (system != stored) {
    await platform.write(stored.isEmpty ? null : stored);
    await prefs.setString(platformLocaleKey, stored);
  }
}
