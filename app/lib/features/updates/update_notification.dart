import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../push/push_notifications.dart';
import '../push/push_payload.dart';
import 'release_info.dart';

const _excerptLines = 5;
const _excerptLength = 400;

/// First lines of the release notes without Markdown markup; empty when there are none.
String releaseExcerpt(String notes) {
  final lines = <String>[];
  for (var line in notes.split('\n')) {
    line = line
        .trim()
        .replaceFirst(RegExp(r'^#{1,6}\s*'), '')
        .replaceFirst(RegExp(r'^[-*+]\s+'), '• ')
        .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
        .replaceAll(RegExp(r'\*\*|__|`'), '');
    if (line.isNotEmpty) lines.add(line);
    if (lines.length == _excerptLines) break;
  }
  final text = lines.join('\n');
  return text.length <= _excerptLength ? text : '${text.substring(0, _excerptLength).trimRight()}…';
}

/// System notification about a new release. Faked in tests.
class UpdateNotifications {
  const UpdateNotifications();

  /// False without the notification permission; the release is then announced once it is granted.
  Future<bool> canNotify() async => Platform.isAndroid && await notificationsEnabled();

  Future<void> show(ReleaseInfo release) async {
    final l = await notificationLanguage();
    final id = 'app_update:${release.version}';
    // Only the newest release is worth announcing.
    await clear();
    final excerpt = releaseExcerpt(release.notes);
    await showNotification(
      id: id,
      category: PushCategory.updates,
      title: l.notifgroupsUpdateTitle('${release.version}'),
      body: excerpt.isEmpty ? l.notifgroupsUpdateNoNotes : excerpt,
      tapData: {'type': 'app_update', 'id': id},
    );
  }

  /// Removes every shown update notification.
  Future<void> clear() => const TrayActions().dismissWhere((category, _) => category == PushCategory.updates);
}

final updateNotificationsProvider = Provider<UpdateNotifications>((ref) => const UpdateNotifications());
