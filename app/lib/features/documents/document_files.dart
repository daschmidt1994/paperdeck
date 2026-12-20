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
  }) async {
    final local = original && doc.hasArchive ? null : await offline(doc.id);
    if (local != null && forPreview) return local;
    final dir = await (await getApplicationCacheDirectory()).createTemp('paperdeck-');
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
    final fallback = '${doc.id}.${!original && doc.isPdf ? 'pdf' : 'bin'}';
    return target.rename(p.join(dir.path, safe.isEmpty || safe == '.' || safe == '..' ? fallback : safe));
  }

  Future<void> save(Document doc, {required bool original}) async {
    final output = await file(doc, original: original);
    try {
      await FilePicker.saveFile(
        fileName: p.basename(output.path),
        bytes: await output.readAsBytes(),
        mimeType: original ? doc.mimeType ?? 'application/octet-stream' : 'application/pdf',
      );
    } finally {
      await output.delete();
    }
  }

  Future<void> share(BuildContext context, List<Document> docs, {required bool original}) async {
    final files = <XFile>[];
    for (final doc in docs) {
      final output = await file(doc, original: original);
      if (!context.mounted) return;
      files.add(XFile(output.path, mimeType: original ? doc.mimeType : 'application/pdf'));
    }
    if (!context.mounted) return;
    final box = context.findRenderObject()! as RenderBox;
    await SharePlus.instance.share(
      ShareParams(files: files, sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size),
    );
  }
}
