import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/push/notification_groups.dart';
import 'package:paperdeck/features/push/push_payload.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeTray implements NotificationTray {
  final active = <int>{};
  final summaries = <PushCategory, GroupSummary>{};
  final cancelled = <int>[];

  @override
  Future<Set<int>> activeIds() async => {...active};

  @override
  Future<void> showSummary(GroupSummary s) async {
    active.add(summaryIdFor(s.category));
    summaries[s.category] = s;
  }

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
    active.remove(id);
  }
}

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final de = lookupAppLocalizations(const Locale('de'));

  test('summary texts are pluralised in both languages', () {
    const docs = PushCategory.documents;
    expect(groupSummaryText(en, docs, ['document_added']), '1 new document');
    expect(groupSummaryText(en, docs, List.filled(3, 'document_added')), '3 new documents');
    expect(groupSummaryText(de, docs, List.filled(3, 'document_inbox')), '3 neue Dokumente');
    // Not everything is new: do not claim it is.
    expect(groupSummaryText(de, docs, ['document_added', 'tag_added']), '2 Dokumentmeldungen');
    expect(groupSummaryText(de, PushCategory.reminders, [null]), '1 Erinnerung');
    expect(groupSummaryText(en, PushCategory.updates, ['app_update']), '1 app update');
    expect(groupSummaryText(en, PushCategory.errors, [null, null]), '2 errors');
    expect(groupSummaryText(de, PushCategory.server, [null, null]), '2 Servermeldungen');
  });

  test('every event and category gets its own id', () {
    final summaries = {for (final c in PushCategory.values) summaryIdFor(c)};
    expect(summaries, hasLength(PushCategory.values.length));
    expect(notificationIdFor('a'), notificationIdFor('a'));
    expect(notificationIdFor('a'), lessThan(summaries.reduce((a, b) => a < b ? a : b)));
  });

  group('bookkeeping', () {
    late Database db;
    late FakeTray tray;
    late NotificationGroups groups;

    setUp(() async {
      sqfliteFfiInit();
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await NotificationGroups.createTable(db);
      tray = FakeTray();
      groups = NotificationGroups(db, tray, en);
    });
    tearDown(() => db.close());

    Future<void> post(int id, PushCategory category, {String type = 'document_added', String? instance}) async {
      await groups.add(
        TrayEntry(
          id: id,
          category: category,
          line: 'line $id',
          data: {'id': 'e$id', 'type': type, 'instance': ?instance},
        ),
      );
      tray.active.add(id);
      await groups.sync(added: {id});
    }

    test('one summary per category, newest line first', () async {
      await post(1, PushCategory.documents);
      await post(2, PushCategory.documents);
      await post(3, PushCategory.updates, type: 'app_update');
      final docs = tray.summaries[PushCategory.documents]!;
      expect(docs.title, 'New documents');
      expect(docs.text, '2 new documents');
      expect(docs.lines, ['line 2', 'line 1']);
      expect(docs.payload['group'], 'documents');
      expect([for (final e in docs.payload['events'] as List) (e as Map)['id']], ['e2', 'e1']);
      expect(tray.summaries[PushCategory.updates]!.text, '1 app update');
    });

    test('counts the new notification although the tray does not list it yet', () async {
      await groups.add(
        const TrayEntry(id: 9, category: PushCategory.errors, line: 'x', data: {'id': 'e9'}),
      );
      await groups.sync(added: {9});
      expect(tray.summaries[PushCategory.errors]!.text, '1 error');
    });

    test('dismissing updates the summary and cancels it with the last child', () async {
      await post(1, PushCategory.documents);
      await post(2, PushCategory.documents);
      await groups.dismiss({2});
      expect(tray.summaries[PushCategory.documents]!.text, '1 new document');
      expect(tray.active, isNot(contains(2)));
      await groups.dismiss({1});
      expect(tray.active, isEmpty);
      expect(tray.cancelled, contains(summaryIdFor(PushCategory.documents)));
    });

    test('forgets notifications the user swiped away', () async {
      await post(1, PushCategory.documents);
      await post(2, PushCategory.documents);
      tray.active.remove(1);
      await groups.sync();
      expect(tray.summaries[PushCategory.documents]!.lines, ['line 2']);
    });

    test('dismisses only the matching notifications', () async {
      await post(1, PushCategory.documents, instance: 'mine');
      await post(2, PushCategory.reminders, instance: 'other');
      await groups.dismissWhere((_, data) => data['instance'] == 'mine');
      expect(tray.active, {2, summaryIdFor(PushCategory.reminders)});
    });
  });
}
