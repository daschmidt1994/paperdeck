import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/storage/cache_db.dart';
import 'task_groups.dart';
import 'upload_queue.dart';

final connectivityProvider = Provider((ref) => Connectivity());
final queuedUploadsProvider = FutureProvider.autoDispose((ref) => ref.watch(uploadQueueProvider).list());
final uploadControllerProvider = NotifierProvider.autoDispose<UploadController, List<UploadStatus>>(
  UploadController.new,
);

enum UploadPhase { sending, processing, queued, success, failed, cancelled, timedOut }

class UploadStatus {
  const UploadStatus(this.id, this.name, this.phase, {this.progress, this.error, this.documentId});
  final String id;
  final String name;
  final UploadPhase phase;
  final double? progress;
  final Object? error;
  final int? documentId;

  bool get active => phase == UploadPhase.sending || phase == UploadPhase.processing;
}

/// One session owns the transfers, retry subscription and polling timers.
/// Capture the build's Ref across awaits so account switches invalidate callbacks.
class UploadController extends Notifier<List<UploadStatus>> {
  final _transfers = <String, CancelToken>{};
  final _timers = <Timer>{};
  final _locked = <String>{};
  bool _draining = false;
  bool _drainAgain = false;
  int _connections = 0;

  @override
  List<UploadStatus> build() {
    final session = ref;
    ref.watch(clientProvider);
    ref.watch(uploadQueueProvider);
    final network = ref.watch(connectivityProvider);
    final subscription = network.onConnectivityChanged.listen(
      (types) {
        if (session.mounted && _online(types)) {
          _connections++;
          unawaited(retryPending());
        }
      },
      onError: (Object _) {
        // The upload itself still detects network failures without radio information.
      },
    );
    ref.onDispose(() {
      subscription.cancel();
      for (final token in _transfers.values) {
        token.cancel();
      }
      for (final timer in _timers) {
        timer.cancel();
      }
      _timers.clear();
      _transfers.clear();
      _locked.clear();
      _draining = false;
      _drainAgain = false;
    });
    scheduleMicrotask(() {
      if (session.mounted) unawaited(retryPending());
    });
    return [];
  }

  bool _online(List<ConnectivityResult> types) => types.any((type) => type != ConnectivityResult.none);

  Future<bool> _connected() async {
    try {
      return _online(await ref.read(connectivityProvider).checkConnectivity());
    } catch (_) {
      return true;
    }
  }

  void _emit(UploadStatus next) {
    state = [
      for (final item in state)
        if (item.id != next.id) item,
      next,
    ];
  }

  void dismiss(String id) => state = state.where((item) => item.id != id || item.active).toList();
  void cancel(String id) => _transfers[id]?.cancel();

  /// Read at most one picked file at a time. Consumption runs independently.
  Future<void> submit(List<UploadFile> files, UploadMetadata metadata) async {
    final session = ref;
    for (final file in files) {
      if (!session.mounted) return;
      await _send(const Uuid().v4(), file, metadata);
    }
  }

  Future<void> retryPending() async {
    if (_draining) {
      _drainAgain = true;
      return;
    }
    _draining = true;
    final session = ref;
    final queue = ref.read(uploadQueueProvider);
    try {
      if (!await _connected() || !session.mounted) return;
      for (final item in await queue.list()) {
        if (!session.mounted) return;
        if (item.pending) await retry(item, automatic: true);
      }
    } catch (_) {
      if (session.mounted) session.invalidate(queuedUploadsProvider);
    } finally {
      if (session.mounted) {
        _draining = false;
        if (_drainAgain) {
          _drainAgain = false;
          unawaited(retryPending());
        }
      }
    }
  }

  Future<void> retry(QueuedUpload item, {bool automatic = false}) async {
    if (!_locked.add(item.id)) return;
    final session = ref;
    final queue = ref.read(uploadQueueProvider);
    try {
      // A manual retry or delete can finish while an earlier batch drains.
      final current = await queue.find(item.id);
      if (!session.mounted || current == null || (automatic && !current.pending)) return;
      await _send(item.id, queue.source(current), UploadMetadata.fromJson(current.metadata), queued: current);
    } catch (e) {
      if (session.mounted) _emit(UploadStatus(item.id, item.name, UploadPhase.failed, error: e));
    } finally {
      if (session.mounted) _locked.remove(item.id);
    }
  }

  Future<void> delete(QueuedUpload item) async {
    if (!_locked.add(item.id)) return;
    final session = ref;
    try {
      await ref.read(uploadQueueProvider).remove(item);
      if (session.mounted) dismiss(item.id);
    } finally {
      if (session.mounted) {
        _locked.remove(item.id);
        session.invalidate(queuedUploadsProvider);
      }
    }
  }

  Future<void> _send(String id, UploadFile file, UploadMetadata metadata, {QueuedUpload? queued}) async {
    final session = ref;
    final client = ref.read(clientProvider);
    final queue = ref.read(uploadQueueProvider);
    final connections = _connections;
    final token = _transfers[id] = CancelToken();
    void update(UploadPhase phase, {double? progress, Object? error}) {
      if (session.mounted) _emit(UploadStatus(id, file.name, phase, progress: progress, error: error));
    }

    Future<void> cancelled() async {
      if (queued != null) await queue.pause(id);
      update(UploadPhase.cancelled);
    }

    update(UploadPhase.sending);
    try {
      final bytes = await file.read();
      if (!session.mounted) return;
      final online = await _connected();
      if (!session.mounted) return;
      if (token.isCancelled) return await cancelled();
      final String taskId;
      try {
        if (!online) throw ApiException(ApiErrorKind.network);
        taskId = await client.uploadDocument(
          bytes: bytes,
          fileName: file.name,
          title: metadata.title ?? file.title,
          created: metadata.created,
          correspondent: metadata.correspondent,
          documentType: metadata.documentType,
          storagePath: metadata.storagePath,
          tags: metadata.tags,
          archiveSerialNumber: metadata.archiveSerialNumber,
          customFields: metadata.customFields,
          cancelToken: token,
          onProgress: (sent, total) {
            if (total > 0 && !token.isCancelled) update(UploadPhase.sending, progress: (sent / total).clamp(0, 1));
          },
        );
      } on ApiException catch (e) {
        if (!session.mounted) return;
        if (token.isCancelled || e.kind == ApiErrorKind.cancelled) return await cancelled();
        if (!e.isOfflineError) rethrow;
        if (queued == null) {
          await queue.save(id, file.name, bytes, metadata);
          if (!session.mounted) return;
          if (token.isCancelled) {
            await queue.pause(id);
            return update(UploadPhase.cancelled);
          }
          // A reconnect can happen before the row is visible to the retry loop.
          if (_connections != connections) unawaited(retryPending());
        } else if (!queued.pending) {
          await queue.mark(queued, null);
        }
        return update(UploadPhase.queued);
      }
      // Once accepted, polling errors must never re-submit the file.
      if (queued != null) await queue.remove(queued);
      if (!session.mounted) return;
      update(UploadPhase.processing);
      session.invalidate(tasksProvider);
      _poll(id, file.name, taskId);
    } catch (e) {
      update(UploadPhase.failed, error: e);
      if (queued != null && session.mounted) {
        await queue.mark(queued, e is ApiException ? e.firstMessage ?? '' : '');
      }
    } finally {
      if (session.mounted) {
        _transfers.remove(id);
        session.invalidate(queuedUploadsProvider);
      }
    }
  }

  void _poll(String id, String name, String taskId) {
    final session = ref;
    final client = ref.read(clientProvider);
    var seconds = 2;
    var stopped = false;
    late Timer deadline;
    late Timer next;

    void finish(UploadPhase phase, {Object? error, int? documentId}) {
      stopped = true;
      for (final timer in [deadline, next]) {
        timer.cancel();
        _timers.remove(timer);
      }
      _emit(UploadStatus(id, name, phase, error: error, documentId: documentId));
      if (phase == UploadPhase.success) session.invalidate(statisticsProvider);
      session.invalidate(tasksProvider);
    }

    Future<void> poll() async {
      _timers.remove(next);
      if (!session.mounted || stopped) return;
      try {
        final tasks = await client.tasks(taskId: taskId);
        if (!session.mounted || stopped) return;
        final task = tasks.where((t) => t.taskId == taskId && t.isFinished).firstOrNull;
        if (task != null) {
          if (task.status == TaskStatus.success) {
            finish(UploadPhase.success, documentId: task.relatedDocumentIds.firstOrNull);
          } else {
            finish(UploadPhase.failed, error: task.result);
          }
          return;
        }
      } catch (e) {
        if (!session.mounted || stopped) return;
        if (e is! ApiException || !e.isOfflineError) {
          finish(UploadPhase.failed, error: e);
          return;
        }
      }
      seconds = (seconds * 2).clamp(2, 10);
      _timers.add(next = Timer(Duration(seconds: seconds), poll));
    }

    _timers.add(deadline = Timer(const Duration(minutes: 5), () => finish(UploadPhase.timedOut)));
    _timers.add(next = Timer(Duration(seconds: seconds), poll));
  }
}
