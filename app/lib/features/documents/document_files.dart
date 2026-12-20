import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/storage/cache_db.dart';

/// Capture the account and client together, before any file or network awaits.
class DocumentFiles {
  DocumentFiles(WidgetRef ref)
    : client = ref.read(clientProvider),
      account = ref.read(activeAccountProvider).id,
      db = ref.read(cacheDbProvider);
  final PaperlessClient client;
  final String account;
  final CacheDb db;

  final _temporary = <Directory>{};

  /// Only directories created for this operation are disposable. Offline copies
  /// are owned by the sync service and may still be in use after the viewer closes.
  Future<void> release() async {
    final dirs = _temporary.toList();
    _temporary.clear();
    for (final dir in dirs) {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // The platform may already have evicted this cache entry.
      }
    }
  }

  Future<File?> offline(int id) async {
    final copy = await db.offline(account, id);
    if (copy == null) return null;
    final file = File(copy.path);
    return await file.exists() && await file.length() > 0 ? file : null;
  }

  Future<File> file(
    Document doc, {
    bool original = false,
    ProgressCallback? progress,
    CancelToken? token,
    bool forPreview = false,
    bool includeId = false,
  }) async {
    final local = original && doc.hasArchive ? null : await offline(doc.id);
    if (local != null && forPreview) return local;
    final dir = await (await getApplicationCacheDirectory()).createTemp('paperdeck-');
    _temporary.add(dir);
    final target = File(p.join(dir.path, 'download'));
    String? name;
    if (local != null) {
      await local.copy(target.path);
    } else {
      name = await client.downloadDocument(
        doc.id,
        target.path,
        original: original,
        onProgress: progress,
        cancelToken: token,
      );
    }
    name ??= original ? doc.originalFileName : doc.archivedFileName ?? doc.originalFileName;
    final safe = p.basename(name ?? '').replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_').trim();
    final pdf = original ? doc.mimeType == 'application/pdf' : doc.isPdf;
    final fallback = '${doc.id}.${pdf ? 'pdf' : 'bin'}';
    final filename = safe.isEmpty || safe == '.' || safe == '..' ? fallback : safe;
    // share_plus copies all attachments into one folder on Android.
    return target.rename(p.join(dir.path, includeId ? '${doc.id}-$filename' : filename));
  }

  Future<void> save(Document doc, {required bool original}) async {
    try {
      final output = await file(doc, original: original);
      await FilePicker.saveFile(
        fileName: p.basename(output.path),
        bytes: await output.readAsBytes(),
        mimeType: original ? doc.mimeType ?? 'application/octet-stream' : 'application/pdf',
      );
    } finally {
      await release();
    }
  }

  Future<void> share(BuildContext context, List<Document> docs, {required bool original}) async {
    try {
      final files = <XFile>[];
      for (final doc in docs) {
        final output = await file(doc, original: original, includeId: docs.length > 1);
        if (!context.mounted) return;
        files.add(XFile(output.path, mimeType: original ? doc.mimeType : 'application/pdf'));
      }
      if (!context.mounted) return;
      final box = context.findRenderObject()! as RenderBox;
      await SharePlus.instance.share(
        ShareParams(files: files, sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size),
      );
    } finally {
      await release();
    }
  }
}
