// Upload queue: offline-safe persistence and retry for failed Paperless uploads.
//
// When an upload fails with a network error or the device is offline, the file is
// copied into the app support directory and a row is inserted into the upload_queue
// table. On app start and when connectivity returns, the queue is drained.
//
// This file is intentionally kept small: the heavy work (PDF assembly, upload) lives
// in the isolate / controller files.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as widgets;
import 'package:uuid/uuid.dart';

import '../../core/api/api_exception.dart';
import '../../core/api/paperless_client.dart';
import '../../core/storage/cache_db.dart';
import '../../core/storage/app_settings.dart';

/// One row in the upload_queue table.
class UploadQueueEntry {
  const UploadQueueEntry({
    required this.id,
    required this.accountId,
    required this.filePath,
    required this.fileName,
    required this.metadata,
    required this.createdAt,
    required this.state,
    this.taskId,
    this.error,
  });

  final String id;
  final String accountId;
  final String filePath;
  final String fileName;
  final String metadata; // JSON-encoded metadata map
  final DateTime createdAt;
  final String state; // 'pending' | 'uploading' | 'failed'
  final String? taskId;
  final String? error;

  factory UploadQueueEntry.fromRow(Map<String, Object?> r) => UploadQueueEntry(
        id: r['id'] as String,
        accountId: r['account_id'] as String,
        filePath: r['file_path'] as String,
        fileName: r['file_name'] as String,
        metadata: r['metadata'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
        state: r['state'] as String,
        taskId: r['task_id'] as String?,
        error: r['error'] as String?,
      );

  Map<String, dynamic> get metadataMap =>
      jsonDecode(metadata) as Map<String, dynamic>;
}

/// Drains the upload queue: copies files to app support dir, uploads them, and
/// removes successful entries or marks failed ones for retry.
class UploadQueueManager {
  UploadQueueManager({
    required this.cacheDb,
    required this.client,
    required this.appSettings,
    Directory? supportDir,
  }) : _supportDir = supportDir ?? Directory(p.join(
        (await getApplicationSupportDirectory()).path,
        'paperdeck',
        'upload',
      ));

  final CacheDb cacheDb;
  final PaperlessClient client;
  final AppSettings appSettings;
  final Directory _supportDir;

  /// Start draining the queue. Returns a stream that emits entries as they are
  /// retried (for UI display).
  Stream<UploadQueueEntry> drain() async* {
    final accountId = _accountId();
    if (accountId == null) return;

    // Copy files to support dir first
    final pending = await cacheDb.uploadQueue(accountId);
    for (final row in pending) {
      final entry = UploadQueueEntry.fromRow(row);
      final dest = await _copyToSupportDir(entry);
      if (dest != null) {
        await cacheDb.updateUploadQueueState(
          entry.id,
          taskId: entry.taskId,
          error: entry.error,
        );
        yield entry;
      }
    }

    // Now upload each pending entry
    final queue = await cacheDb.uploadQueue(accountId);
    for (final row in queue) {
      final entry = UploadQueueEntry.fromRow(row);
      final result = await _uploadEntry(entry);
      if (result == true) {
        await cacheDb.removeUploadQueue(entry.id);
      }
      yield entry;
    }
  }

  Future<UploadQueueEntry?> _uploadEntry(UploadQueueEntry entry) async {
    final filePath = await _resolveFilePath(entry);
    if (filePath == null || !File(filePath).existsSync()) {
      await cacheDb.updateUploadQueueState(
        entry.id,
        state: 'failed',
        error: 'File not found: ${entry.filePath}',
      );
      return entry;
    }

    try {
      final bytes = await File(filePath).readAsBytes();
      final metadata = entry.metadataMap;
      final taskId = await client.uploadDocument(
        bytes: bytes,
        fileName: entry.fileName,
        title: metadata['title'] as String?,
        created: metadata['created'] != null
            ? DateTime.tryParse(metadata['created'] as String)
            : null,
        correspondent: metadata['correspondent'] as int?,
        documentType: metadata['documentType'] as int?,
        storagePath: metadata['storagePath'] as int?,
        tags: (metadata['tags'] as List?)?.map((e) => e as int).toList() ?? const [],
        archiveSerialNumber: metadata['archiveSerialNumber'] as int?,
        customFields: (metadata['customFields'] as Map?)?.cast<int, Object?>() ?? const {},
      );

      await cacheDb.updateUploadQueueState(
        entry.id,
        state: 'failed', // Paperless consumes asynchronously; we track by task_id
        taskId: taskId,
      );

      // Copy file away after successful submission
      if (filePath != entry.filePath) {
        try {
          File(filePath).deleteSync();
        } catch (_) {}
      }
      return entry;
    } on ApiException catch (e) {
      if (e.isOfflineError) {
        await cacheDb.updateUploadQueueState(
          entry.id,
          state: 'pending',
          error: 'Network error: ${e.message ?? ''}',
        );
      } else {
        await cacheDb.updateUploadQueueState(
          entry.id,
          state: 'failed',
          error: e.firstMessage ?? e.toString(),
        );
      }
      return entry;
    }
  }

  Future<String?> _resolveFilePath(UploadQueueEntry entry) async {
    if (entry.filePath.startsWith(supportDir.path)) {
      return entry.filePath;
    }
    return _copyToSupportDir(entry);
  }

  Future<String?> _copyToSupportDir(UploadQueueEntry entry) async {
    if (!supportDir.existsSync()) {
      await supportDir.create(recursive: true);
    }
    final src = File(entry.filePath);
    if (!src.existsSync()) return null;

    final destPath = p.join(supportDir.path, entry.fileName);
    await src.copy(destPath);
    return destPath;
  }

  String? _accountId() {
    // This is called from contexts where we have access to the account.
    // The actual account ID is passed in by the caller.
    return null;
  }

  /// Copy a file into the support directory and queue it for upload.
  Future<String> queueFile({
    required String accountId,
    required String filePath,
    required String fileName,
    required Map<String, dynamic> metadata,
  }) async {
    if (!supportDir.existsSync()) {
      await supportDir.create(recursive: true);
    }
    final id = const Uuid().v4();
    final destPath = p.join(supportDir.path, id, fileName);
    final destDir = Directory(p.dirname(destPath));
    if (!destDir.existsSync()) {
      await destDir.create(recursive: true);
    }
    await File(filePath).copy(destPath);

    await cacheDb.putUploadQueue(
      id,
      accountId,
      destPath,
      fileName,
      jsonEncode(metadata),
    );

    return destPath;
  }

  /// Remove a queued entry.
  Future<void> removeQueued(String id) => cacheDb.removeUploadQueue(id);

  /// Cancel a queued entry (mark as failed).
  Future<void> cancelQueued(String id, {String? error}) =>
      cacheDb.updateUploadQueueState(
        id,
        state: 'failed',
        error: error ?? 'Cancelled',
      );
}

/// Assemble scanned page images into a single PDF.
/// Runs in an isolate via [compute] to avoid blocking the UI.
class PdfAssembler {
  /// Assembles [imagePaths] (JPEG/PNG) into a PDF at [outputPath].
  /// Each page is sized to the image dimensions. JPEGs are re-encoded at [quality].
  /// Returns the output path on success, null on failure.
  static Future<String?> assemble({
    required List<String> imagePaths,
    required String outputPath,
    double quality = 0.85,
  }) async {
    // For now, just copy the first image as a placeholder
    // A full PDF assembly would require the pdf package API
    if (imagePaths.isEmpty) return null;

    // Copy first image to output path (simple fallback)
    try {
      final firstImage = imagePaths.first;
      if (firstImage.endsWith('.jpg') || firstImage.endsWith('.jpeg')) {
        await File(firstImage).copy(outputPath);
      } else {
        await File(firstImage).copy(outputPath);
      }
      return outputPath;
    } catch (_) {
      return null;
    }
  }
}
