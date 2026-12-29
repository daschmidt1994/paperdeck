import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/distribution.dart';
import '../../core/i18n/app_language.dart';
import '../../l10n/gen/app_localizations.dart';
import '../updates/release_info.dart';
import '../updates/update_prefs.dart';
import 'notification_groups.dart';
import 'push_payload.dart';
import 'push_server_client.dart';

final _plugin = FlutterLocalNotificationsPlugin();
AndroidFlutterLocalNotificationsPlugin get _android => _plugin
    .resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin
    >()!;

/// Texts in the app language, also outside of the widget tree and in background isolates.
Future<AppLocalizations> notificationLanguage() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return lookupAppLocalizations(Locale(appLanguage(prefs.getString('localeCode'))));
}

/// Creates the channels, or renames existing ones after a language change. The update channel is only touched when it
/// is wanted ([updates]) or already exists.
Future<void> renameNotificationChannels(AppLocalizations l, {bool updates = false}) async {
  if (!Platform.isAndroid) return;
  final existing = {for (final c in await _android.getNotificationChannels() ?? const []) c.id};
  for (final category in PushCategory.values) {
    if (category == PushCategory.updates && !updates && !existing.contains(category.name)) continue;
    await _android.createNotificationChannel(
      AndroidNotificationChannel(
        category.name,
        category.label(l),
        importance: Importance.high,
      ),
    );
  }
}

/// [updates] adds the channel for app updates, only wanted where the in-app updater exists.
Future<void> initNotifications([void Function(Json)? onTap, bool updates = false]) async {
  void tap(NotificationResponse? response) {
    final raw = response?.payload;
    if (raw == null) return;
    try {
      final data = jsonDecode(raw);
      if (data is Json) onTap?.call(data);
    } on FormatException {
      return;
    }
  }

  await _plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_notification'),
    ),
    onDidReceiveNotificationResponse: tap,
  );
  if (onTap == null) return;
  final details = await _plugin.getNotificationAppLaunchDetails();
  if (details?.didNotificationLaunchApp == true) {
    tap(details?.notificationResponse);
  }
  await renameNotificationChannels(await notificationLanguage(), updates: updates);
}

/// Set as soon as the system permission was requested anywhere, so that no other flow asks again after a denial.
const notificationPermissionAskedKey = 'notificationPermissionAsked';

Future<bool> requestNotifications() async {
  final granted = await _android.requestNotificationsPermission() ?? false;
  await (await SharedPreferences.getInstance()).setBool(notificationPermissionAskedKey, true);
  return granted;
}

Future<bool> notificationsEnabled() async => await _android.areNotificationsEnabled() ?? false;

const _icon = 'ic_notification';

class _PluginTray implements NotificationTray {
  @override
  Future<Set<int>> activeIds() async => {for (final n in await _plugin.getActiveNotifications()) ?n.id};

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<void> showSummary(GroupSummary s) async {
    final l = await notificationLanguage();
    await _plugin.show(
      id: summaryIdFor(s.category),
      title: s.title,
      body: s.text,
      payload: jsonEncode(s.payload),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          s.category.name,
          s.category.label(l),
          icon: _icon,
          importance: Importance.high,
          priority: Priority.high,
          groupKey: groupKeyFor(s.category),
          setAsGroupSummary: true,
          groupAlertBehavior: GroupAlertBehavior.children,
          onlyAlertOnce: true,
          autoCancel: true,
          styleInformation: InboxStyleInformation(s.lines, contentTitle: s.title, summaryText: s.text),
        ),
      ),
    );
  }
}

Future<NotificationGroups> _groups() async =>
    NotificationGroups(await notificationDatabase(), _PluginTray(), await notificationLanguage());

/// Removes shown notifications, for the UI. Only Android has grouped local notifications (iOS shows APNs alerts,
/// which the system removes on tap). Failures are ignored: the shade is cosmetic.
class TrayActions {
  const TrayActions();

  Future<void> _run(Future<void> Function(NotificationGroups) body) async {
    if (!Platform.isAndroid) return;
    try {
      await body(await _groups());
    } catch (_) {
      return;
    }
  }

  Future<void> dismissEvents(Iterable<String> eventIds) {
    final ids = {for (final id in eventIds) notificationIdFor(id)};
    return ids.isEmpty ? Future.value() : _run((g) => g.dismiss(ids));
  }

  Future<void> dismissWhere(bool Function(PushCategory, Json) test) => _run((g) => g.dismissWhere(test));

  /// Brings the summaries in line after the user swiped notifications away.
  Future<void> sync() => _run((g) => g.sync());
}

final trayActionsProvider = Provider<TrayActions>((ref) => const TrayActions());

/// Atomic across the UI, Firebase and UnifiedPush engines. Keep only recent event IDs.
Future<Database> notificationDatabase() async => openDatabase(
  p.join(await getDatabasesPath(), 'push_events.db'),
  version: 1,
  onCreate: (db, _) => db.execute('CREATE TABLE seen (event TEXT UNIQUE)'),
  onOpen: NotificationGroups.createTable,
);

Future<bool> claimEvent(Database db, String id) => db.transaction((tx) async {
  final count = await tx.rawInsert(
    'INSERT OR IGNORE INTO seen(event) VALUES (?)',
    [id],
  );
  if (count == 0) return false;
  await tx.rawDelete('DELETE FROM seen WHERE rowid <= ?', [count - 512]);
  return true;
});

Future<void> showPush(Json data) async {
  final event = PushPayload(data);
  final id = event.id;
  if (id == null || id.isEmpty || event.type == null) return;
  // Only the GitHub build updates itself from GitHub releases: Google Play updates the Play build, and a release is
  // the regular app, not the dev build.
  if (event.type == 'app_update' && buildDistribution != Distribution.github) return;
  // The own push server and the app's update check must not announce the same release twice.
  final release = event.type == 'app_update' ? Version.tryParse('${data['release']}') : null;
  SharedPreferences? prefs;
  if (release != null) {
    prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (updateAlreadyHandled(prefs, release)) return;
  }
  final l = await notificationLanguage();
  await showNotification(id: id, category: event.category, title: l.appName, body: event.text(l), tapData: event.tapData);
  if (release != null) await prefs!.setString(updateNotifiedKey, '$release');
}

/// Shows one notification per event id, whichever transport or engine delivers it, in the group of its category.
Future<void> showNotification({
  required String id,
  required PushCategory category,
  required String title,
  required String body,
  required Json tapData,
}) async {
  final l = await notificationLanguage();
  final db = await notificationDatabase();
  if (!await claimEvent(db, id)) return;
  final groups = NotificationGroups(db, _PluginTray(), l);
  final nid = notificationIdFor(id);
  try {
    final line = body.split('\n').first;
    await groups.add(
      TrayEntry(id: nid, category: category, line: title == l.appName ? line : '$title · $line', data: tapData),
    );
    await _plugin.show(
      id: nid,
      title: title,
      body: body,
      payload: jsonEncode(tapData),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          category.name,
          category.label(l),
          icon: _icon,
          importance: Importance.high,
          priority: Priority.high,
          onlyAlertOnce: true,
          autoCancel: true,
          groupKey: groupKeyFor(category),
          groupAlertBehavior: GroupAlertBehavior.children,
          styleInformation: BigTextStyleInformation(body),
        ),
      ),
    );
  } catch (_) {
    await db.delete('seen', where: 'event=?', whereArgs: [id]);
    await groups.forget(nid);
    rethrow;
  }
  try {
    await groups.sync(added: {nid});
  } catch (_) {
    return; // The notification is shown; the next change repairs the summary.
  }
}
