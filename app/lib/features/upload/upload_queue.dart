import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/accounts/session.dart';
import '../../core/storage/cache_db.dart';

class UploadFile {
  const UploadFile(this.name, this.read);
  final String name;
  final Future<Uint8List> Function() read;

  String get title => p.basenameWithoutExtension(name);
}

/// Common metadata for both immediate and deferred submissions.
class UploadMetadata {
  const UploadMetadata({
    this.title,
    this.created,
    this.correspondent,
    this.documentType,
    this.storagePath,
    this.tags = const [],
    this.archiveSerialNumber,
    this.customFields = const {},
  });

  final String? title;
  final DateTime? created;
  final int? correspondent;
  final int? documentType;
  final int? storagePath;
  final List<int> tags;
  final int? archiveSerialNumber;
  final Map<int, Object?> customFields;

  Map<String, dynamic> toJson() => {
    'title': title,
    'created': created?.toIso8601String(),
    'correspondent': correspondent,
    'documentType': documentType,
    'storagePath': storagePath,
    'tags': tags,
    'archiveSerialNumber': archiveSerialNumber,
    'customFields': {for (final e in customFields.entries) '${e.key}': e.value},
  };

  factory UploadMetadata.fromJson(Map<String, dynamic> json) => UploadMetadata(
    title: json['title'] as String?,
    created: json['created'] == null ? null : DateTime.parse(json['created'] as String),
    correspondent: json['correspondent'] as int?,
    documentType: json['documentType'] as int?,
    storagePath: json['storagePath'] as int?,
    tags: (json['tags'] as List?)?.cast<int>() ?? const [],
    archiveSerialNumber: json['archiveSerialNumber'] as int?,
    customFields: {for (final e in (json['customFields'] as Map? ?? {}).entries) int.parse(e.key as String): e.value},
  );
}

final uploadQueueProvider = Provider(
  (ref) => UploadQueue(ref.watch(cacheDbProvider), ref.watch(activeAccountProvider).id, getApplicationSupportDirectory),
);

class UploadQueue {
  UploadQueue(this.db, this.account, this.support);
  final CacheDb db;
  final String account;
  final Future<Directory> Function() support;

  Future<List<QueuedUpload>> list() => db.uploadQueue(account);

  Future<QueuedUpload?> find(String id) => db.queuedUpload(account, id);

  Future<void> pause(String id) => db.pauseUpload(account, id);

  // iOS can move the app container, so resolve relative paths on each launch.
  Future<File> _file(String path) async {
    if (p.basename(path) != path || path == '.' || path == '..') {
      throw const FormatException();
    }
    return File(p.join(CacheDb.uploadDirectory(await support(), account).path, path));
  }

  Future<void> save(String id, String name, Uint8List bytes, UploadMetadata metadata) async {
    final file = await _file(id);
    await file.parent.create(recursive: true);
    try {
      await file.writeAsBytes(bytes, flush: true);
      await db.putUploadQueue(
        account,
        QueuedUpload(id: id, name: name, path: id, created: DateTime.now(), metadata: metadata.toJson()),
      );
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  UploadFile source(QueuedUpload item) => UploadFile(item.name, () async => (await _file(item.path)).readAsBytes());

  Future<void> mark(QueuedUpload item, String? error) => db.setUploadError(account, item.id, error);

  Future<void> remove(QueuedUpload item) async {
    final file = await _file(item.path);
    await db.removeUploadQueue(account, item.id);
    if (await file.exists()) await file.delete();
  }
}
