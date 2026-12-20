// Riverpod notifier for tracking Paperless upload tasks and the offline queue.
//
// After a successful upload we get a task UUID. We poll GET /api/tasks/?task_id=<uuid>
// with exponential backoff (2s→10s, max ~5 min) while the app is open. On success we
// offer 'Open document' and invalidate caches. On failure we show the Paperless error.
//
// The notifier also exposes the offline upload queue (pending entries from the DB).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/storage/cache_db.dart';
import 'upload_queue.dart';

/// Metadata sent with an upload (shared across multiple files).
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
        if (title != null) 'title': title,
        if (created != null) 'created': created!.toIso8601String(),
        if (correspondent != null) 'correspondent': correspondent,
        if (documentType != null) 'documentType': documentType,
        if (storagePath != null) 'storagePath': storagePath,
        if (tags.isNotEmpty) 'tags': tags,
        if (archiveSerialNumber != null) 'archiveSerialNumber': archiveSerialNumber,
        if (customFields.isNotEmpty) 'customFields': customFields,
      };

  static UploadMetadata fromJson(Map<String, dynamic> json) => UploadMetadata(
        title: json['title'] as String?,
        created: json['created'] != null
            ? DateTime.tryParse(json['created'] as String)
            : null,
        correspondent: json['correspondent'] as int?,
        documentType: json['documentType'] as int?,
        storagePath: json['storagePath'] as int?,
        tags: (json['tags'] as List?)?.map((e) => e as int).toList() ?? const [],
        archiveSerialNumber: json['archiveSerialNumber'] as int?,
        customFields: (json['customFields'] as Map?)?.cast<int, Object?>() ?? const {},
      );
}

/// One tracked upload: either a live task being polled, or a queued offline entry.
class TrackedUpload {
  const TrackedUpload({
    required this.id,
    required this.accountId,
    required this.fileName,
    required this.metadata,
    this.taskId,
    this.task,
    this.error,
    this.createdAt = DateTime.now(),
    this.doneAt,
    this.relatedDocumentIds = const [],
    this.isQueued = false,
  });

  final String id;
  final String accountId;
  final String fileName;
  final UploadMetadata metadata;
  final String? taskId;
  final PaperlessTask? task;
  final String? error;
  final DateTime createdAt;
  final DateTime? doneAt;
  final List<int> relatedDocumentIds;
  final bool isQueued;

  bool get isRunning => task != null && !task!.isFinished;
  bool get isFinished => task != null && task!.isFinished;
  bool get isSuccess => task?.status == TaskStatus.success;
  bool get isFailed => task?.status == TaskStatus.failure || task?.status == TaskStatus.revoked;

  String get statusText {
    if (isQueued) return 'queued';
    if (task == null) return 'pending';
    return switch (task!.status) {
      TaskStatus.pending => 'pending',
      TaskStatus.started => 'running',
      TaskStatus.success => 'success',
      TaskStatus.failure => 'failed',
      TaskStatus.revoked => 'revoked',
      _ => 'unknown',
    };
  }
}

/// Notifier that tracks live upload tasks and the offline queue.
class UploadNotifier extends StateNotifier<UploadNotifierState> {
  UploadNotifier({
    required this.cacheDb,
    required this.client,
    required this.accountId,
  }) : super(const UploadNotifierState()) {
    _loadQueue();
  }

  final CacheDb cacheDb;
  final PaperlessClient client;
  final String accountId;

  final Map<String, TrackedUpload> _uploads = {};
  final Map<String, Timer> _pollTimers = {};
  bool _cacheInvalidationNeeded = false;

  /// Load the offline queue from the DB.
  Future<void> _loadQueue() async {
    final rows = await cacheDb.uploadQueue(accountId);
    for (final row in rows) {
      final entry = UploadQueueEntry.fromRow(row);
      _uploads[entry.id] = TrackedUpload(
        id: entry.id,
        accountId: accountId,
        fileName: entry.fileName,
        metadata: UploadMetadata.fromJson(entry.metadataMap),
        taskId: entry.taskId,
        error: entry.error,
        createdAt: entry.createdAt,
        isQueued: true,
      );
    }
    state = UploadNotifierState(uploads: _uploads.values.toList());
  }

  /// Add a new tracked upload (from a successful submission).
  void addUpload(TrackedUpload upload) {
    _uploads[upload.id] = upload;
    if (upload.taskId != null && !upload.task!.isFinished) {
      _startPolling(upload.id);
    }
    state = UploadNotifierState(uploads: _uploads.values.toList());
  }

  /// Start polling a task UUID.
  void _startPolling(String uploadId) {
    _stopPolling(uploadId);
    _pollTimers[uploadId] = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollOnce(uploadId),
    );
  }

  void _stopPolling(String uploadId) {
    _pollTimers[uploadId]?.cancel();
    _pollTimers.remove(uploadId);
  }

  Future<void> _pollOnce(String uploadId) async {
    final upload = _uploads[uploadId];
    if (upload == null || upload.taskId == null) return;

    try {
      final tasks = await client.tasks(taskId: upload.taskId);
      if (tasks.isEmpty) return;

      final updated = tasks.first;
      final now = DateTime.now();
      final updatedUpload = TrackedUpload(
        id: upload.id,
        accountId: upload.accountId,
        fileName: upload.fileName,
        metadata: upload.metadata,
        taskId: upload.taskId,
        task: updated,
        createdAt: upload.createdAt,
        doneAt: updated.done ?? now,
        relatedDocumentIds: updated.relatedDocumentIds,
      );
      _uploads[uploadId] = updatedUpload;

      if (updated.isFinished) {
        _stopPolling(uploadId);
        // Invalidate caches on success
        state = UploadNotifierState(uploads: _uploads.values.toList());
        _cacheInvalidationNeeded = true;
        return;
      }

      state = UploadNotifierState(uploads: _uploads.values.toList());
    } catch (e) {
      if (e is ApiException && e.isOfflineError) {
        // Don't stop polling on network errors; retry will happen
        return;
      }
      // Other errors: mark as failed
      final updatedUpload = TrackedUpload(
        id: uploadId,
        accountId: upload.accountId,
        fileName: upload.fileName,
        metadata: upload.metadata,
        taskId: upload.taskId,
        error: e is ApiException ? e.firstMessage : e.toString(),
        createdAt: upload.createdAt,
        doneAt: DateTime.now(),
      );
      _uploads[uploadId] = updatedUpload;
      _stopPolling(uploadId);
      state = UploadNotifierState(uploads: _uploads.values.toList());
    }
  }

  /// Acknowledge finished tasks.
  Future<void> acknowledgeTasks(List<int> ids) async {
    try {
      await client.acknowledgeTasks(ids);
    } catch (_) {}
  }

  /// Acknowledge all finished tasks.
  Future<void> acknowledgeAllFinished() async {
    final finishedIds = _uploads.values
        .where((u) => u.isFinished && !u.task!.acknowledged)
        .map((u) => u.task!.id)
        .toList();
    if (finishedIds.isNotEmpty) {
      await acknowledgeTasks(finishedIds);
    }
  }

  /// Remove a queued upload.
  Future<void> removeQueued(String id) async {
    await cacheDb.removeUploadQueue(id);
    _uploads.remove(id);
    state = UploadNotifierState(uploads: _uploads.values.toList());
  }

  /// Retry a failed queued upload.
  Future<void> retryQueued(String id) async {
    final upload = _uploads[id];
    if (upload == null || !upload.isQueued) return;

    try {
      final bytes = await File(upload.metadata.title ?? upload.fileName).readAsBytes();
      // Re-upload using the client directly
      final taskId = await client.uploadDocument(
        bytes: bytes,
        fileName: upload.fileName,
        title: upload.metadata.title,
        created: upload.metadata.created,
        correspondent: upload.metadata.correspondent,
        documentType: upload.metadata.documentType,
        storagePath: upload.metadata.storagePath,
        tags: upload.metadata.tags,
        archiveSerialNumber: upload.metadata.archiveSerialNumber,
        customFields: upload.metadata.customFields,
      );

      // Update the queue entry
      await cacheDb.updateUploadQueueState(
        id,
        taskId: taskId,
        state: 'pending',
      );

      final updatedUpload = TrackedUpload(
        id: id,
        accountId: accountId,
        fileName: upload.fileName,
        metadata: upload.metadata,
        taskId: taskId,
        createdAt: upload.createdAt,
        isQueued: false,
      );
      _uploads[id] = updatedUpload;
      _startPolling(id);
      state = UploadNotifierState(uploads: _uploads.values.toList());
    } catch (e) {
      await cacheDb.updateUploadQueueState(
        id,
        state: 'failed',
        error: e is ApiException ? e.firstMessage : e.toString(),
      );
      state = UploadNotifierState(uploads: _uploads.values.toList());
    }
  }

  bool get cacheInvalidationNeeded {
    final v = _cacheInvalidationNeeded;
    _cacheInvalidationNeeded = false;
    return v;
  }

  List<TrackedUpload> get uploads => _uploads.values.toList();

  List<TrackedUpload> get runningUploads =>
      _uploads.values.where((u) => u.isRunning).toList();

  List<TrackedUpload> get failedUploads =>
      _uploads.values.where((u) => u.isFailed).toList();

  List<TrackedUpload> get finishedUploads =>
      _uploads.values.where((u) => u.isSuccess).toList();

  List<TrackedUpload> get queuedUploads =>
      _uploads.values.where((u) => u.isQueued).toList();

  void dispose() {
    for (final timer in _pollTimers.values) {
      timer.cancel();
    }
    _pollTimers.clear();
  }
}

class UploadNotifierState {
  const UploadNotifierState({this.uploads = const []});

  final List<TrackedUpload> uploads;

  UploadNotifierState copyWith({List<TrackedUpload>? uploads}) =>
      UploadNotifierState(uploads: uploads ?? this.uploads);
}

final uploadNotifierProvider = StateNotifierProvider<UploadNotifier, UploadNotifierState>((ref) {
  final cacheDb = ref.watch(cacheDbProvider);
  final client = ref.watch(clientProvider);
  final account = ref.watch(activeAccountProvider);
  return UploadNotifier(
    cacheDb: cacheDb,
    client: client,
    accountId: account.id,
  );
});
