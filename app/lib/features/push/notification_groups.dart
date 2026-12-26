import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../../l10n/gen/app_localizations.dart';
import 'push_payload.dart';
import 'push_server_client.dart';

/// Notification id of one event. Deterministic, so it can be cancelled knowing only the event id.
int notificationIdFor(String eventId) =>
    int.parse(sha256.convert(utf8.encode(eventId)).toString().substring(0, 7), radix: 16);

/// Summary ids lie above the 28 bits of [notificationIdFor].
int summaryIdFor(PushCategory category) => 0x10000000 + category.index;

String groupKeyFor(PushCategory category) => 'at.daschmidt.paperdeck.${category.name}';

const _newDocumentTypes = {'document_added', 'document_inbox', 'document_processed'};

/// "3 new documents", "2 reminders" … for the children of one group. [types] has one entry per child.
String groupSummaryText(AppLocalizations l, PushCategory category, List<String?> types) {
  final n = types.length;
  return switch (category) {
    PushCategory.documents =>
      types.every(_newDocumentTypes.contains) ? l.notifgroupsNewDocuments(n) : l.notifgroupsDocuments(n),
    PushCategory.errors => l.notifgroupsErrors(n),
    PushCategory.reminders => l.notifgroupsReminders(n),
    PushCategory.server => l.notifgroupsServer(n),
    PushCategory.updates => l.notifgroupsAppUpdates(n),
  };
}

/// One single notification as remembered for its group summary.
class TrayEntry {
  const TrayEntry({required this.id, required this.category, required this.line, required this.data});
  final int id;
  final PushCategory category;
  final String line;

  /// Tap payload of the notification.
  final Json data;
}

class GroupSummary {
  const GroupSummary({
    required this.category,
    required this.title,
    required this.text,
    required this.lines,
    required this.payload,
  });
  final PushCategory category;
  final String title, text;
  final List<String> lines;
  final Json payload;
}

/// The part of the system notification shade the group logic needs. Faked in tests.
abstract class NotificationTray {
  Future<Set<int>> activeIds();
  Future<void> showSummary(GroupSummary summary);
  Future<void> cancel(int id);
}

const _summaryLines = 7;
const _summaryEvents = 50;

/// Keeps one summary per category in step with the notifications that are really shown. The database remembers what
/// each notification said (Android does not return payloads), the tray says which of them still exist.
class NotificationGroups {
  NotificationGroups(this.db, this.tray, this.l);
  final Database db;
  final NotificationTray tray;
  final AppLocalizations l;

  static Future<void> createTable(Database db) => db.execute(
    'CREATE TABLE IF NOT EXISTS tray (nid INTEGER PRIMARY KEY, category TEXT, line TEXT, data TEXT)',
  );

  /// Call before showing the notification, so that another isolate already finds its line.
  Future<void> add(TrayEntry e) => db.transaction((tx) async {
    await tx.rawInsert('INSERT OR REPLACE INTO tray(nid, category, line, data) VALUES (?, ?, ?, ?)', [
      e.id,
      e.category.name,
      e.line,
      jsonEncode(e.data),
    ]);
    await tx.rawDelete('DELETE FROM tray WHERE rowid <= (SELECT MAX(rowid) FROM tray) - 200');
  });

  Future<void> forget(int id) => db.delete('tray', where: 'nid=?', whereArgs: [id]);

  /// Newest first.
  Future<List<TrayEntry>> _entries() async => [
    for (final row in await db.query('tray', orderBy: 'rowid DESC'))
      TrayEntry(
        id: row['nid']! as int,
        category: PushCategory.values.asNameMap()[row['category']] ?? PushCategory.server,
        line: row['line']! as String,
        data: jsonDecode(row['data']! as String) as Json,
      ),
  ];

  static Future<void> _queue = Future.value();

  /// Updates or cancels every group summary. Android posts and cancels asynchronously, so the ids the caller just
  /// [added] or [removed] override what the tray reports.
  Future<void> sync({Set<int> added = const {}, Set<int> removed = const {}}) {
    final run = _queue.then((_) => _sync(added, removed));
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _sync(Set<int> added, Set<int> removed) async {
    final active = await tray.activeIds();
    final shown = {...active, ...added}..removeAll(removed);
    final entries = await _entries();
    for (final category in PushCategory.values) {
      final children = [
        for (final e in entries)
          if (e.category == category && shown.contains(e.id)) e,
      ];
      if (children.isEmpty) {
        if (active.contains(summaryIdFor(category))) await tray.cancel(summaryIdFor(category));
        continue;
      }
      await tray.showSummary(
        GroupSummary(
          category: category,
          title: category.label(l),
          text: groupSummaryText(l, category, [for (final e in children) e.data['type'] as String?]),
          lines: [for (final e in children.take(_summaryLines)) e.line],
          payload: {
            'type': 'group',
            'group': category.name,
            'events': [for (final e in children.take(_summaryEvents)) e.data],
          },
        ),
      );
    }
  }

  /// Removes single notifications from the shade and updates their summaries.
  Future<void> dismiss(Set<int> ids) async {
    for (final id in ids) {
      await tray.cancel(id);
    }
    await sync(removed: ids);
  }

  /// Dismisses every shown notification matching [test].
  Future<void> dismissWhere(bool Function(PushCategory category, Json data) test) async {
    final active = await tray.activeIds();
    await dismiss({
      for (final e in await _entries())
        if (active.contains(e.id) && test(e.category, e.data)) e.id,
    });
  }
}
