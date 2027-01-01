import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// Local SQLite database: JSON response cache (offline browsing), offline document index and the upload queue.
/// All rows are scoped by account id so several Paperless instances never mix.
class CacheDb {
  CacheDb._(this._db);

  final Database _db;
  Database get raw => _db;

  static const _version = 3;

  static Future<CacheDb> open(String path, {DatabaseFactory? factory}) async {
    final f = factory ?? databaseFactory;
    final db = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _version,
        onUpgrade: (db, from, _) async {
          if (from < 2) await _createReminderTables(db);
          // Copies stored before version 3 were kept by hand or by automatic downloads: they stay pinned.
          if (from < 3) await db.execute('ALTER TABLE offline_docs ADD COLUMN via_view INTEGER NOT NULL DEFAULT 0');
        },
        onCreate: (db, _) async {
          await _createReminderTables(db);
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
              via_view INTEGER NOT NULL DEFAULT 0,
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
        },
      ),
    );
    return CacheDb._(db);
  }

  /// Opens an existing database for reading next to the app's own connection; null when the app has not created it yet.
  ///
  /// For the documents provider, whose Flutter engine lives in the same process as the app's. sqflite shares one
  /// native connection per path between all engines of a process (`singleInstance`): a second engine would get the
  /// app's connection, including a transaction that happens to be open on it. A separate read-only connection cannot
  /// interfere; SQLite's file locks make it wait for a running write. It never creates or migrates the schema.
  static Future<CacheDb?> openReadOnly(String path, {DatabaseFactory? factory}) async {
    if (!await File(path).exists()) return null;
    final db = await (factory ?? databaseFactory).openDatabase(
      path,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    return CacheDb._(db);
  }

  /// Reminder rules of the hosted push mode (user data) and the fire times already planned for the relay.
  static Future<void> _createReminderTables(Database db) async {
    await db.execute('''
      CREATE TABLE reminder_rules(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id TEXT NOT NULL,
        json TEXT NOT NULL)''');
    await db.execute('''
      CREATE TABLE reminder_plan(
        account_id TEXT NOT NULL,
        key TEXT NOT NULL,
        ideal INTEGER NOT NULL,
        fire_at INTEGER NOT NULL,
        PRIMARY KEY(account_id, key))''');
  }

  // ----------------------------------------------------------- reminder rules (hosted push)

  /// Stored rules as written by [putReminderRule], each with its local `id`.
  Future<List<Map<String, dynamic>>> reminderRules(String accountId) async {
    final rows = await _db.query('reminder_rules', where: 'account_id = ?', whereArgs: [accountId], orderBy: 'id');
    return [
      for (final r in rows) {...jsonDecode(r['json'] as String) as Map<String, dynamic>, 'id': '${r['id']}'},
    ];
  }

  /// Inserts ([id] null) or replaces a rule; returns its id. Ids are never reused.
  Future<String> putReminderRule(String accountId, Map<String, dynamic> rule, {String? id}) async {
    final json = jsonEncode({...rule}..remove('id'));
    if (id == null) return '${await _db.insert('reminder_rules', {'account_id': accountId, 'json': json})}';
    await _db.update(
      'reminder_rules',
      {'json': json},
      where: 'account_id = ? AND id = ?',
      whereArgs: [accountId, int.parse(id)],
    );
    return id;
  }

  Future<void> deleteReminderRule(String accountId, String id) async {
    await _db.delete('reminder_rules', where: 'account_id = ? AND id = ?', whereArgs: [accountId, int.parse(id)]);
    await _db.delete('reminder_plan', where: 'account_id = ? AND key LIKE ?', whereArgs: [accountId, 'r$id:%']);
  }

  /// Planned fire times by reminder key.
  Future<Map<String, ({DateTime ideal, DateTime fireAt})>> reminderPlan(String accountId) async {
    DateTime time(Object? ms) => DateTime.fromMillisecondsSinceEpoch(ms as int, isUtc: true);
    final rows = await _db.query('reminder_plan', where: 'account_id = ?', whereArgs: [accountId]);
    return {for (final r in rows) r['key'] as String: (ideal: time(r['ideal']), fireAt: time(r['fire_at']))};
  }

  /// Upserts [plan] and forgets entries that fired before [pruneBefore].
  Future<void> saveReminderPlan(
    String accountId,
    Map<String, ({DateTime ideal, DateTime fireAt})> plan, {
    required DateTime pruneBefore,
  }) async {
    final batch = _db.batch();
    for (final e in plan.entries) {
      batch.insert('reminder_plan', {
        'account_id': accountId,
        'key': e.key,
        'ideal': e.value.ideal.millisecondsSinceEpoch,
        'fire_at': e.value.fireAt.millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    batch.delete(
      'reminder_plan',
      where: 'account_id = ? AND fire_at < ?',
      whereArgs: [accountId, pruneBefore.millisecondsSinceEpoch],
    );
    await batch.commit(noResult: true);
  }

  // ----------------------------------------------------------- JSON cache

  Future<void> put(String accountId, String key, Object? value) => _db.insert('kv_cache', {
    'account_id': accountId,
    'key': key,
    'json': jsonEncode(value),
    'updated_at': DateTime.now().millisecondsSinceEpoch,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<CachedValue?> get(String accountId, String key) async {
    final rows = await _db.query(
      'kv_cache',
      where: 'account_id = ? AND key = ?',
      whereArgs: [accountId, key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return CachedValue(
      jsonDecode(r['json'] as String),
      DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
    );
  }

  /// Every cached value whose key starts with [prefix].
  Future<Map<String, Object?>> getPrefix(String accountId, String prefix) async {
    final rows = await _db.query(
      'kv_cache',
      columns: ['key', 'json'],
      where: 'account_id = ? AND key LIKE ?',
      whereArgs: [accountId, '$prefix%'],
    );
    return {for (final r in rows) r['key'] as String: jsonDecode(r['json'] as String)};
  }

  Future<void> deletePrefix(String accountId, String prefix) =>
      _db.delete('kv_cache', where: 'account_id = ? AND key LIKE ?', whereArgs: [accountId, '$prefix%']);

  // Settings can purge a single instance without losing pending uploads (keepUploads).
  Future<void> clearAccount(String accountId, {Directory? support, bool keepUploads = false}) async {
    // Drop private queue copies along with the account.
    if (!keepUploads && (await uploadQueue(accountId)).isNotEmpty) {
      final dir = uploadDirectory(support ?? await getApplicationSupportDirectory(), accountId);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
    await _db.delete('kv_cache', where: 'account_id = ?', whereArgs: [accountId]);
    await _db.delete('offline_docs', where: 'account_id = ?', whereArgs: [accountId]);
    // Like pending uploads, reminder rules are user data: a cache purge (keepUploads) keeps them.
    if (!keepUploads) {
      await _db.delete('upload_queue', where: 'account_id = ?', whereArgs: [accountId]);
      await _db.delete('reminder_rules', where: 'account_id = ?', whereArgs: [accountId]);
      await _db.delete('reminder_plan', where: 'account_id = ?', whereArgs: [accountId]);
    }
    await _db.delete('sync_log', where: 'account_id = ?', whereArgs: [accountId]);
  }

  Future<int> cacheSizeBytes({String? accountId}) async {
    final r = await _db.rawQuery(
      'SELECT COALESCE(SUM(LENGTH(CAST(json AS BLOB))), 0) AS s FROM kv_cache'
      '${accountId == null ? '' : ' WHERE account_id = ?'}',
      [?accountId],
    );
    return (r.first['s'] as int?) ?? 0;
  }

  Future<void> clearJsonCache() => _db.delete('kv_cache');

  // ----------------------------------------------------------- offline documents

  /// [viaView]: stored only because the document matches an offline view, so a sync removes it again once the
  /// document leaves every offline view. Copies kept by hand or by automatic downloads use false.
  Future<void> putOffline(
    String accountId,
    int docId,
    String path,
    int size,
    String? modified, {
    bool viaView = false,
  }) => _db.insert('offline_docs', {
    'account_id': accountId,
    'doc_id': docId,
    'path': path,
    'size': size,
    'modified': modified,
    'downloaded_at': DateTime.now().millisecondsSinceEpoch,
    'via_view': viaView ? 1 : 0,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<OfflineDoc?> offline(String accountId, int docId) async {
    final rows = await _db.query(
      'offline_docs',
      where: 'account_id = ? AND doc_id = ?',
      whereArgs: [accountId, docId],
    );
    return rows.isEmpty ? null : OfflineDoc.fromRow(rows.first);
  }

  Future<List<OfflineDoc>> offlineDocs(String accountId) async {
    final rows = await _db.query('offline_docs', where: 'account_id = ?', whereArgs: [accountId]);
    return rows.map(OfflineDoc.fromRow).toList();
  }

  Future<void> removeOffline(String accountId, int docId) =>
      _db.delete('offline_docs', where: 'account_id = ? AND doc_id = ?', whereArgs: [accountId, docId]);

  // ----------------------------------------------------------- sync log

  Future<void> log(String accountId, String level, String message) async {
    await _db.insert('sync_log', {
      'account_id': accountId,
      'at': DateTime.now().millisecondsSinceEpoch,
      'level': level,
      'message': message,
    });
    await _db.rawDelete(
      'DELETE FROM sync_log WHERE id NOT IN (SELECT id FROM sync_log ORDER BY id DESC LIMIT 500)',
    );
  }

  Future<List<Map<String, Object?>>> logs(String accountId) =>
      _db.query('sync_log', where: 'account_id = ?', whereArgs: [accountId], orderBy: 'id DESC', limit: 500);

  Future<void> close() => _db.close();

  // ----------------------------------------------------------- upload queue

  static Directory uploadDirectory(Directory support, String accountId) {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(accountId)) throw const FormatException();
    return Directory(p.join(support.path, 'uploads', accountId));
  }

  Future<void> putUploadQueue(String accountId, QueuedUpload entry) => _db.insert('upload_queue', {
    'id': entry.id,
    'account_id': accountId,
    'file_path': entry.path,
    'file_name': entry.name,
    'metadata': jsonEncode(entry.metadata),
    'created_at': entry.created.millisecondsSinceEpoch,
    'state': 'pending',
  });

  /// Failed submissions remain visible until explicitly retried or deleted.
  Future<List<QueuedUpload>> uploadQueue(String accountId) async {
    final rows = await _db.query(
      'upload_queue',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'created_at ASC, rowid ASC',
    );
    return rows.map(QueuedUpload.fromRow).toList();
  }

  Future<QueuedUpload?> queuedUpload(String accountId, String id) async {
    final rows = await _db.query(
      'upload_queue',
      where: 'account_id = ? AND id = ?',
      whereArgs: [accountId, id],
      limit: 1,
    );
    return rows.isEmpty ? null : QueuedUpload.fromRow(rows.single);
  }

  /// Keep the user's offline copy but stop automatic retries after cancellation.
  Future<void> pauseUpload(String accountId, String id) => _db.update(
    'upload_queue',
    {'state': 'paused', 'error': null},
    where: 'account_id = ? AND id = ?',
    whereArgs: [accountId, id],
  );

  Future<void> setUploadError(String accountId, String id, String? error) => _db.update(
    'upload_queue',
    {'state': error == null ? 'pending' : 'failed', 'error': error},
    where: 'account_id = ? AND id = ?',
    whereArgs: [accountId, id],
  );

  Future<void> removeUploadQueue(String accountId, String id) => _db.delete(
    'upload_queue',
    where: 'account_id = ? AND id = ?',
    whereArgs: [accountId, id],
  );
}

class QueuedUpload {
  const QueuedUpload({
    required this.id,
    required this.path,
    required this.name,
    required this.created,
    required this.metadata,
    this.paused = false,
    this.error,
  });

  final String id;
  final String path;
  final String name;
  final DateTime created;
  final Map<String, dynamic> metadata;
  final String? error;
  final bool paused;
  bool get pending => error == null && !paused;

  factory QueuedUpload.fromRow(Map<String, Object?> row) => QueuedUpload(
    id: row['id'] as String,
    path: row['file_path'] as String,
    name: row['file_name'] as String,
    created: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    metadata: jsonDecode(row['metadata'] as String) as Map<String, dynamic>,
    error: row['error'] as String?,
    paused: row['state'] == 'paused',
  );
}

class CachedValue {
  const CachedValue(this.value, this.updatedAt);
  final Object? value;
  final DateTime updatedAt;
}

class OfflineDoc {
  const OfflineDoc({
    required this.accountId,
    required this.docId,
    required this.path,
    required this.size,
    this.modified,
    required this.downloadedAt,
    this.viaView = false,
  });

  final String accountId;
  final int docId;
  final String path;
  final int size;
  final String? modified;
  final DateTime downloadedAt;

  /// Stored because of an offline view, not pinned (see [CacheDb.putOffline]).
  final bool viaView;

  factory OfflineDoc.fromRow(Map<String, Object?> r) => OfflineDoc(
    accountId: r['account_id'] as String,
    docId: r['doc_id'] as int,
    path: r['path'] as String,
    size: r['size'] as int,
    modified: r['modified'] as String?,
    downloadedAt: DateTime.fromMillisecondsSinceEpoch(r['downloaded_at'] as int),
    viaView: r['via_view'] == 1,
  );
}
