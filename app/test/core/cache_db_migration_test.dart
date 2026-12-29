import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Schema of version 1 (app 0.1.0 – before Paperdeck Push), copied from git history: an update must keep every row.
Future<void> _createV1(Database db) async {
  await db.execute('''
    CREATE TABLE kv_cache(
      account_id TEXT NOT NULL,
      key TEXT NOT NULL,
      json TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY(account_id, key))''');
  await db.execute('''
    CREATE TABLE offline_docs(
      account_id TEXT NOT NULL,
      doc_id INTEGER NOT NULL,
      path TEXT NOT NULL,
      size INTEGER NOT NULL,
      modified TEXT,
      downloaded_at INTEGER NOT NULL,
      PRIMARY KEY(account_id, doc_id))''');
  await db.execute('''
    CREATE TABLE upload_queue(
      id TEXT PRIMARY KEY,
      account_id TEXT NOT NULL,
      file_path TEXT NOT NULL,
      file_name TEXT NOT NULL,
      metadata TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      state TEXT NOT NULL,
      task_id TEXT,
      error TEXT)''');
  await db.execute('''
    CREATE TABLE sync_log(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      account_id TEXT NOT NULL,
      at INTEGER NOT NULL,
      level TEXT NOT NULL,
      message TEXT NOT NULL)''');
}

Future<void> _seed(Database db) async {
  await db.insert('kv_cache', {'account_id': 'a', 'key': 'labels', 'json': '{"n":1}', 'updated_at': 1000});
  await db.insert('offline_docs', {
    'account_id': 'a',
    'doc_id': 7,
    'path': '/x/offline/a/7.pdf',
    'size': 42,
    'modified': '2026-01-01T00:00:00Z',
    'downloaded_at': 2000,
  });
  await db.insert('upload_queue', {
    'id': 'u1',
    'account_id': 'a',
    'file_path': '/x/uploads/a/u1.pdf',
    'file_name': 'Rechnung ä.pdf',
    'metadata': '{}',
    'created_at': 3000,
    'state': 'pending',
  });
}

void main() {
  late Directory dir;

  setUpAll(sqfliteFfiInit);
  setUp(() async => dir = await Directory.systemTemp.createTemp('cache_db_migration'));
  tearDown(() => dir.delete(recursive: true));

  for (final from in [1, 2]) {
    test('upgrading a version $from database keeps cached data, offline copies and pending uploads', () async {
      final path = p.join(dir.path, 'cache.db');
      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: from,
          onCreate: (db, _) async {
            await _createV1(db);
            if (from >= 2) {
              await db.execute(
                'CREATE TABLE reminder_rules(id INTEGER PRIMARY KEY AUTOINCREMENT, '
                'account_id TEXT NOT NULL, json TEXT NOT NULL)',
              );
              await db.execute(
                'CREATE TABLE reminder_plan(account_id TEXT NOT NULL, key TEXT NOT NULL, '
                'ideal INTEGER NOT NULL, fire_at INTEGER NOT NULL, PRIMARY KEY(account_id, key))',
              );
              await db.insert('reminder_rules', {'account_id': 'a', 'json': '{"name":"Frist"}'});
            }
          },
        ),
      );
      await _seed(old);
      await old.close();

      final db = await CacheDb.open(path, factory: databaseFactoryFfi);

      expect((await db.get('a', 'labels'))?.value, {'n': 1});
      final offline = await db.offlineDocs('a');
      expect(offline.map((d) => (d.docId, d.size, d.viaView)), [(7, 42, false)]);
      final queue = await db.uploadQueue('a');
      expect(queue.map((u) => u.name), ['Rechnung ä.pdf']);
      final rules = await db.reminderRules('a');
      expect(rules.map((r) => r['name']), from >= 2 ? ['Frist'] : isEmpty);
      // The new tables work after the upgrade.
      await db.putReminderRule('a', {'name': 'Neu'});
      expect((await db.reminderRules('a')).length, from >= 2 ? 2 : 1);
    });
  }
}
