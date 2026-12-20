import 'dart:convert';

import 'package:sqflite/sqflite.dart';

/// Local SQLite database: JSON response cache (offline browsing), offline document index and the upload queue.
/// All rows are scoped by account id so several Paperless instances never mix.
class CacheDb {
  CacheDb._(this._db);

  final Database _db;
  Database get raw => _db;

  static const _version = 1;

  static Future<CacheDb> open(String path, {DatabaseFactory? factory}) async {
    final f = factory ?? databaseFactory;
    final db = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _version,
        onCreate: (db, _) async {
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
        },
      ),
    );
    return CacheDb._(db);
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

  Future<void> deletePrefix(String accountId, String prefix) =>
      _db.delete('kv_cache', where: 'account_id = ? AND key LIKE ?', whereArgs: [accountId, '$prefix%']);

  // Settings can purge a single instance without losing pending uploads.
  Future<void> clearAccount(String accountId, {bool keepUploads = false}) async {
    await _db.delete('kv_cache', where: 'account_id = ?', whereArgs: [accountId]);
    await _db.delete('offline_docs', where: 'account_id = ?', whereArgs: [accountId]);
    if (!keepUploads) await _db.delete('upload_queue', where: 'account_id = ?', whereArgs: [accountId]);
    await _db.delete('sync_log', where: 'account_id = ?', whereArgs: [accountId]);
  }

  Future<int> cacheSizeBytes({String? accountId}) async {
    final r = await _db.rawQuery(
      'SELECT COALESCE(SUM(LENGTH(CAST(json AS BLOB))), 0) AS s FROM kv_cache'
      '${accountId == null ? '' : ' WHERE account_id = ?'}',
      [if (accountId != null) accountId],
    );
    return (r.first['s'] as int?) ?? 0;
  }

  Future<void> clearJsonCache() => _db.delete('kv_cache');

  // ----------------------------------------------------------- offline documents

  Future<void> putOffline(String accountId, int docId, String path, int size, String? modified) =>
      _db.insert('offline_docs', {
        'account_id': accountId,
        'doc_id': docId,
        'path': path,
        'size': size,
        'modified': modified,
        'downloaded_at': DateTime.now().millisecondsSinceEpoch,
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
  });

  final String accountId;
  final int docId;
  final String path;
  final int size;
  final String? modified;
  final DateTime downloadedAt;

  factory OfflineDoc.fromRow(Map<String, Object?> r) => OfflineDoc(
    accountId: r['account_id'] as String,
    docId: r['doc_id'] as int,
    path: r['path'] as String,
    size: r['size'] as int,
    modified: r['modified'] as String?,
    downloadedAt: DateTime.fromMillisecondsSinceEpoch(r['downloaded_at'] as int),
  );
}
