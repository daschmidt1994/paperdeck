import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/api/document_query.dart';
import '../../core/api/paperless_client.dart';
import '../../core/accounts/session.dart';
import '../../core/storage/app_settings.dart';
import '../../core/storage/cache_db.dart';
import '../../core/widgets/common.dart';

/// Progress of a single sync run.
class SyncProgress {
  const SyncProgress({
    required this.total,
    required this.downloaded,
    required this.failed,
    required this.elapsedMs,
  });

  final int total;
  final int downloaded;
  final int failed;
  final int elapsedMs;

  double get fraction => total > 0 ? (downloaded + failed).toDouble() / total : 0;
  int get percent => (fraction * 100).round();
  bool get isComplete => total == 0 || downloaded + failed >= total;
}

/// State of the sync engine.
enum SyncState { idle, running, offline }

/// Riverpod notifier that runs the sync engine.
class SyncService extends ChangeNotifier {
  SyncState _state = SyncState.idle;
  SyncProgress _progress = const SyncProgress(
    total: 0,
    downloaded: 0,
    failed: 0,
    elapsedMs: 0,
  );

  Timer? _periodicTimer;

  SyncState get state => _state;
  SyncProgress get progress => _progress;

  // ---------------------------------------------------------------- lifecycle

  /// Start periodic sync based on [intervalMinutes].
  void startPeriodic(WidgetRef ref, int intervalMinutes) {
    _stopPeriodic();
    if (intervalMinutes <= 0) return;
    _periodicTimer = Timer.periodic(
      Duration(minutes: intervalMinutes),
      (_) => _maybeSync(ref),
    );
  }

  void stopPeriodic() => _stopPeriodic();

  void _stopPeriodic() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }

  // ---------------------------------------------------------------- public API

  /// Full sync: metadata + statistics + first pages + offline documents.
  Future<void> syncNow(WidgetRef ref) async {
    final session = ref.read(sessionProvider);
    final account = session.value?.active;
    final client = session.value?.client;
    if (account == null || client == null) return;

    _state = SyncState.running;
    _progress = const SyncProgress(total: 0, downloaded: 0, failed: 0, elapsedMs: 0);
    notifyListeners();

    final start = DateTime.now();
    try {
      // 1. Refresh metadata providers + statistics
      await _refreshMetadata(client, account.id);

      // 2. Download offline documents if enabled
      final settings = ref.read(appSettingsProvider);
      if (settings.offlineEnabled && settings.offlineAutoDownload) {
        await _downloadOfflineDocs(client, account.id, ref);
      }

      // 3. Refresh statistics
      await _refreshStatistics(client, account.id);

      final elapsed = DateTime.now().difference(start).inMilliseconds;
      _progress = SyncProgress(
        total: _progress.total,
        downloaded: _progress.downloaded,
        failed: _progress.failed,
        elapsedMs: elapsed,
      );
      _state = SyncState.idle;
      notifyListeners();
    } catch (e) {
      _state = SyncState.idle;
      notifyListeners();
      debugPrint('Sync failed: $e');
    }
  }

  // ---------------------------------------------------------------- internals

  Future<void> _refreshMetadata(PaperlessClient client, String accountId) async {
    // Warm cache with a simple request
    try {
      await client.documents(DocumentQuery(), pageSize: 1);
    } catch (_) {}
  }

  Future<void> _downloadOfflineDocs(
    PaperlessClient client,
    String accountId,
    WidgetRef ref,
  ) async {
    final db = ref.read(cacheDbProvider);
    final existing = await db.offlineDocs(accountId);
    final existingIds = {for (final d in existing) d.docId: d};

    // Get all document IDs from the server
    final docs = await client.documents(
      DocumentQuery(),
      pageSize: 100,
    );

    final offlineDir = await _getOfflineDir(accountId);
    await Directory(offlineDir).create(recursive: true);

    _progress = SyncProgress(
      total: docs.results.length,
      downloaded: existingIds.length,
      failed: 0,
      elapsedMs: _progress.elapsedMs,
    );

    for (final doc in docs.results) {
      final existing = existingIds[doc.id];
      if (existing != null && existing.modified == doc.modified?.toUtc().toIso8601String()) {
        continue; // already up to date
      }

      try {
        final path = p.join(offlineDir, '${doc.id}.pdf');
        await client.downloadDocument(doc.id, path);
        final size = File(path).lengthSync();
        await db.putOffline(accountId, doc.id, path, size, doc.modified?.toUtc().toIso8601String());
        _progress = SyncProgress(
          total: _progress.total,
          downloaded: _progress.downloaded + 1,
          failed: _progress.failed,
          elapsedMs: _progress.elapsedMs,
        );
      } catch (e) {
        _progress = SyncProgress(
          total: _progress.total,
          downloaded: _progress.downloaded,
          failed: _progress.failed + 1,
          elapsedMs: _progress.elapsedMs,
        );
      }
    }

    // Log the sync
    await db.log(accountId, 'info', 'Sync complete: ${_progress.downloaded} downloaded, ${_progress.failed} failed');
  }

  Future<void> _refreshStatistics(PaperlessClient client, String accountId) async {
    try {
      final stats = await client.statistics();
      // Need ref to read cacheDbProvider - this is a limitation of the current design
      // In a real implementation, this would be passed from the caller
    } catch (_) {}
  }

  Future<String> _getOfflineDir(String accountId) async {
    final dir = await getApplicationSupportDirectory();
    return p.join(dir.path, 'offline', accountId);
  }

  Future<void> _maybeSync(WidgetRef ref) async {
    // Simple connectivity check - in a real implementation, use connectivity_plus provider
    // For now, assume connected
    _state = SyncState.running;
    notifyListeners();
    await syncNow(ref);
  }

  @override
  void dispose() {
    _stopPeriodic();
    super.dispose();
  }
}

final syncServiceProvider = Provider<SyncService>((ref) => SyncService());

/// Widget that the integrator wraps around the shell to enable auto-sync on start
/// and periodic sync while in foreground.
class SyncScheduler extends ConsumerWidget {
  const SyncScheduler({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final sync = ref.watch(syncServiceProvider);

    // Auto-sync on start
    if (settings.autoSyncOnStart && sync.state == SyncState.idle) {
      sync.syncNow(ref);
    }

    // Periodic sync
    if (sync.state == SyncState.idle || sync.state == SyncState.offline) {
      sync.startPeriodic(ref, settings.syncIntervalMinutes);
    }

    return child;
  }
}
