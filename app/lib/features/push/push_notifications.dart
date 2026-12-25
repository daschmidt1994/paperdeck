import 'dart:convert';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../l10n/gen/app_localizations.dart';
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
  final lang =
      prefs.getString('localeCode') ??
      PlatformDispatcher.instance.locale.languageCode;
  return lookupAppLocalizations(Locale(lang == 'de' ? 'de' : 'en'));
}

Future<void> initNotifications([void Function(Json)? onTap]) async {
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
  final l = await notificationLanguage();
  for (final category in PushCategory.values) {
    await _android.createNotificationChannel(
      AndroidNotificationChannel(
        category.name,
        category.label(l),
        importance: Importance.high,
      ),
    );
  }
}

Future<bool> requestNotifications() async =>
    await _android.requestNotificationsPermission() ?? false;

/// Atomic across the UI, Firebase and UnifiedPush engines. Keep only recent event IDs.
Future<Database> notificationDatabase() async => openDatabase(
  p.join(await getDatabasesPath(), 'push_events.db'),
  version: 1,
  onCreate: (db, _) => db.execute('CREATE TABLE seen (event TEXT UNIQUE)'),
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
  final l = await notificationLanguage();
  await showNotification(id: id, category: event.category, title: l.appName, body: event.text(l), tapData: event.tapData);
}

/// Shows one notification per event id, whichever transport or engine delivers it.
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
  try {
    await _plugin.show(
      id: int.parse(
        sha256.convert(utf8.encode(id)).toString().substring(0, 7),
        radix: 16,
      ),
      title: title,
      body: body,
      payload: jsonEncode(tapData),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          category.name,
          category.label(l),
          importance: Importance.high,
          priority: Priority.high,
          onlyAlertOnce: true,
          styleInformation: BigTextStyleInformation(body),
        ),
      ),
    );
  } catch (_) {
    await db.delete('seen', where: 'event=?', whereArgs: [id]);
    rethrow;
  }
}
