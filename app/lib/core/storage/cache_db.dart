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

  // Settings can purge a single instance without losing pending uploads (keepUploads).
  Future<void> clearAccount(String accountId, {Directory? support, bool keepUploads = false}) async {
    // Drop private queue copies along with the account.
    if (!keepUploads && (await uploadQueue(accountId)).isNotEmpty) {
      final dir = uploadDirectory(support ?? await getApplicationSupportDirectory(), accountId);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
    await _db.delete('kv_cache', where: 'account_id = ?', whereArgs: [accountId]);
    await _db.delete('offline_docs', where: 'account_id = ?', whereArgs: [accountId]);
    if (!keepUploads) await _db.delete('upload_queue', where: 'account_id = ?', whereArgs: [accountId]);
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
