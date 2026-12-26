import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/distribution.dart';
import '../../core/storage/app_settings.dart';
import 'release_info.dart';
import 'update_notification.dart';
import 'update_prefs.dart';

/// How often the automatic check may hit the network.
const autoCheckInterval = Duration(hours: 12);

/// True when the automatic check is due. A stored time in the future (clock change) counts as due.
bool shouldAutoCheck(DateTime? lastCheck, DateTime now, {Duration interval = autoCheckInterval}) {
  if (lastCheck == null || lastCheck.isAfter(now)) return true;
  return now.difference(lastCheck) >= interval;
}

enum UpdateCheckError { network, rateLimited, invalidResponse }

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.kind);
  final UpdateCheckError kind;

  @override
  String toString() => 'UpdateCheckException($kind)';
}

/// Where the newest release comes from. Faked in tests.
abstract class ReleaseSource {
  /// Raw JSON of the latest published release, or null when the repository has none.
  Future<Map<String, dynamic>?> latestRelease();
}

class GithubReleaseSource implements ReleaseSource {
  GithubReleaseSource({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://api.github.com',
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
              headers: {'Accept': 'application/vnd.github+json'},
              validateStatus: (_) => true,
            ),
          );

  final Dio _dio;

  @override
  Future<Map<String, dynamic>?> latestRelease() async {
    final Response<dynamic> response;
    try {
      response = await _dio.get<dynamic>('/repos/$updateRepository/releases/latest');
    } on DioException {
      throw const UpdateCheckException(UpdateCheckError.network);
    }
    final status = response.statusCode ?? 0;
    if (status == 404) return null;
    if (status == 403 || status == 429) throw const UpdateCheckException(UpdateCheckError.rateLimited);
    final data = response.data;
    if (status != 200 || data is! Map<String, dynamic>) {
      throw const UpdateCheckException(UpdateCheckError.invalidResponse);
    }
    return data;
  }
}

final releaseSourceProvider = Provider<ReleaseSource>((ref) => GithubReleaseSource());

/// Version of the running app (without build number).
final currentVersionProvider = FutureProvider<Version?>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return Version.tryParse(info.version);
});

final updateClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class UpdateState {
  const UpdateState({this.latest, this.lastCheck, this.dismissed, this.autoCheck = true, this.checking = false});

  /// Latest published release known (may be the installed one or older).
  final ReleaseInfo? latest;
  final DateTime? lastCheck;

  /// Version string whose banner the user dismissed.
  final String? dismissed;
  final bool autoCheck;
  final bool checking;

  UpdateState copyWith({
    ReleaseInfo? latest,
    bool clearLatest = false,
    DateTime? lastCheck,
    String? dismissed,
    bool? autoCheck,
    bool? checking,
  }) => UpdateState(
    latest: clearLatest ? null : latest ?? this.latest,
    lastCheck: lastCheck ?? this.lastCheck,
    dismissed: dismissed ?? this.dismissed,
    autoCheck: autoCheck ?? this.autoCheck,
    checking: checking ?? this.checking,
  );
}

/// Result of a manual check.
enum UpdateCheckResult { available, upToDate }

class UpdateController extends Notifier<UpdateState> {
  static const _kLastCheck = 'updatesLastCheck';
  static const _kLatest = 'updatesLatestRelease';
  static const _kDismissed = updateDismissedKey;
  static const _kAuto = 'updatesAutoCheck';

  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  @override
  UpdateState build() {
    final p = ref.watch(sharedPreferencesProvider);
    final last = p.getInt(_kLastCheck);
    return UpdateState(
      latest: ReleaseInfo.decode(p.getString(_kLatest)),
      lastCheck: last == null ? null : DateTime.fromMillisecondsSinceEpoch(last),
      dismissed: p.getString(_kDismissed),
      autoCheck: p.getBool(_kAuto) ?? true,
    );
  }

  /// Network check, always. Throws [UpdateCheckException].
  Future<UpdateCheckResult> checkNow() async {
    state = state.copyWith(checking: true);
    try {
      final json = await ref.read(releaseSourceProvider).latestRelease();
      final release = ReleaseInfo.fromJson(json);
      final now = ref.read(updateClockProvider)();
      await _prefs.setInt(_kLastCheck, now.millisecondsSinceEpoch);
      if (json != null && release != null) {
        await _prefs.setString(_kLatest, jsonEncode(json));
      } else {
        await _prefs.remove(_kLatest);
      }
      state = UpdateState(latest: release, lastCheck: now, dismissed: state.dismissed, autoCheck: state.autoCheck);
    } finally {
      state = state.copyWith(checking: false);
    }
    return await _isNewer(state.latest) ? UpdateCheckResult.available : UpdateCheckResult.upToDate;
  }

  /// Check on app start: only when enabled and the last check is at least [autoCheckInterval] ago. Never throws.
  Future<void> autoCheckIfDue() async {
    if (!state.autoCheck || state.checking) return;
    if (!shouldAutoCheck(state.lastCheck, ref.read(updateClockProvider)())) return;
    try {
      await checkNow();
    } on UpdateCheckException {
      // Silent: the next start tries again, a manual check reports the reason.
    }
  }

  Future<void> dismiss(ReleaseInfo release) async {
    final v = release.version.toString();
    state = state.copyWith(dismissed: v);
    await _prefs.setString(_kDismissed, v);
    await ref.read(updateNotificationsProvider).clear();
  }

  /// Posts one system notification for a newer release the user has neither been told about nor dismissed. Does
  /// nothing without the updater or with the automatic check switched off. Never throws.
  Future<void> notifyIfNew() async {
    if (!ref.read(updatesSupportedProvider)) return;
    try {
      final notifications = ref.read(updateNotificationsProvider);
      final current = await ref.read(currentVersionProvider.future);
      if (current == null) return;
      // The server push may have recorded a version in another isolate.
      await _prefs.reload();
      final notified = Version.tryParse(_prefs.getString(updateNotifiedKey));
      final release = state.latest;
      if (release == null || !(release.version > current)) {
        // Installed meanwhile: a notification about it is obsolete.
        if (notified != null && !(notified > current)) await notifications.clear();
        return;
      }
      if (!state.autoCheck || updateAlreadyHandled(_prefs, release.version)) return;
      if (!await notifications.canNotify()) return;
      await notifications.show(release);
      await _prefs.setString(updateNotifiedKey, '${release.version}');
    } on Exception {
      return; // Repeated on the next start or resume.
    }
  }

  /// The user is looking at this release: no notification needed any more.
  Future<void> markSeen(ReleaseInfo release) async {
    await _prefs.setString(updateNotifiedKey, '${release.version}');
    await ref.read(updateNotificationsProvider).clear();
  }

  Future<void> setAutoCheck(bool value) async {
    state = state.copyWith(autoCheck: value);
    await _prefs.setBool(_kAuto, value);
  }

  Future<bool> _isNewer(ReleaseInfo? r) async {
    final current = await ref.read(currentVersionProvider.future);
    return r != null && current != null && r.version > current;
  }
}

final updateControllerProvider = NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

/// Whether the in-app updater exists: the GitHub distribution on Android. Every updater entry point, the release
/// check and the update notification are gated on this. Overridden in tests.
final updatesSupportedProvider = Provider<bool>(
  (ref) =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      ref.watch(distributionProvider) == Distribution.github,
);

/// The release to offer, when it is newer than the installed version.
final availableUpdateProvider = Provider<ReleaseInfo?>((ref) {
  if (!ref.watch(updatesSupportedProvider)) return null;
  final latest = ref.watch(updateControllerProvider).latest;
  final current = ref.watch(currentVersionProvider).value;
  if (latest == null || current == null || !(latest.version > current)) return null;
  return latest;
});

/// Same as [availableUpdateProvider] but null after the user dismissed that version's banner.
final updateBannerProvider = Provider<ReleaseInfo?>((ref) {
  final r = ref.watch(availableUpdateProvider);
  if (r == null || ref.watch(updateControllerProvider).dismissed == r.version.toString()) return null;
  return r;
});
