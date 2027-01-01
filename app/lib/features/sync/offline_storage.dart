import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/accounts/session.dart';
import '../../core/storage/cache_db.dart';
import '../../core/widgets/document_thumbnail.dart';
import '../documents_provider/kept_scans.dart';
import '../documents_provider/provider_ids.dart';

final offlineRootProvider = Provider((ref) => getApplicationSupportDirectory);

final storageUsageProvider = FutureProvider.autoDispose<int>((ref) async {
  final id = ref.watch(activeAccountProvider).id;
  final db = ref.watch(cacheDbProvider);
  final dir = offlineDirectory(await ref.watch(offlineRootProvider)(), id);
  var total = await db.cacheSizeBytes(accountId: id) + await ThumbnailCache.sizeBytes(accountId: id);
  if (await dir.exists()) {
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        final stat = await entity.stat();
        if (stat.type == FileSystemEntityType.file) total += stat.size;
      }
    }
  }
  return total;
});

Directory offlineDirectory(Directory root, String id) => Directory(p.join(root.path, 'offline', id));

Future<void> clearLocalFiles(Directory root, String id) async {
  final dir = offlineDirectory(root, id);
  if (await dir.exists()) await dir.delete(recursive: true);
  await ThumbnailCache.clear(accountId: id);
  // Files the documents provider downloaded for other apps; the thumbnails live in the same cache directory.
  final cache = (await ThumbnailCache.root()).parent;
  final provided = providerCacheDirectory(cache, id);
  if (await provided.exists()) await provided.delete(recursive: true);
  await deleteKeptScans(cache); // Not stored per account.
}

Future<void> clearLocalData(CacheDb db, Directory root, String id) async {
  await clearLocalFiles(root, id);
  await db.clearAccount(id, keepUploads: true);
}

class MissingOfflineFile implements Exception {}

String offlineKey(int id) => 'offline.$id';

/// Export without contacting the server. Keep file contents off the UI isolate.
/// Older, manually saved files may have only the local index metadata.
Future<int> writeOfflineZip(CacheDb db, String accountId, File target) async {
  final entries = <({String path, int id, String json})>[];
  for (final doc in await db.offlineDocs(accountId)) {
    final file = File(doc.path);
    if (!await file.exists() || await file.length() != doc.size) {
      throw MissingOfflineFile();
    }
    final metadata = (await db.get(accountId, offlineKey(doc.docId)))?.value;
    entries.add((
      path: file.path,
      id: doc.docId,
      json: jsonEncode({
        if (metadata is Map<String, dynamic>) ...metadata,
        'id': doc.docId,
        'modified': doc.modified,
        'size': doc.size,
        'downloaded_at': doc.downloadedAt.toUtc().toIso8601String(),
      }),
    ));
  }
  if (entries.isEmpty) return 0;
  await Isolate.run(() {
    final zip = ZipFileEncoder()..create(target.path, level: ZipFileEncoder.store);
    try {
      for (final item in entries) {
        zip.addFileSync(File(item.path), 'documents/${item.id}${p.extension(item.path)}');
        zip.addArchiveFile(ArchiveFile.string('metadata/${item.id}.json', item.json));
      }
    } finally {
      zip.closeSync();
    }
  });
  return entries.length;
}
