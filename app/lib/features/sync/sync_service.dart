import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/data/repository.dart';
import '../../core/storage/app_settings.dart';
import '../../core/storage/cache_db.dart';
import '../../core/storage/offline_ids.dart';
import 'offline_storage.dart';

final wifiProvider = Provider<Future<bool> Function()>(
  (ref) =>
      () async => (await Connectivity().checkConnectivity()).contains(ConnectivityResult.wifi),
);

final wifiChangesProvider = Provider<Stream<bool>>(
  (ref) => Connectivity().onConnectivityChanged.map((results) => results.contains(ConnectivityResult.wifi)),
);

final syncServiceProvider = NotifierProvider<SyncService, SyncProgress>(SyncService.new);

enum SyncPhase { idle, running, complete, wifiRequired, failed, maintenance }

class SyncProgress {
  const SyncProgress(this.phase, {this.checked = 0, this.total = 0, this.error});
  final SyncPhase phase;
  final int checked;
  final int total;
  final Object? error;
  bool get busy => phase == SyncPhase.running || phase == SyncPhase.maintenance;
}

class SyncService extends Notifier<SyncProgress> {
  @override
  SyncProgress build() {
    ref.watch(sessionProvider.select((s) => s.value?.client));
    return const SyncProgress(SyncPhase.idle);
  }

  // Serialise exports and purges with scheduled downloads.
  Future<void> maintain(Future<void> Function() task) async {
    if (state.busy) return;
    final run = ref;
    state = const SyncProgress(SyncPhase.maintenance);
    try {
      await task();
    } finally {
      if (run.mounted) {
        state = const SyncProgress(SyncPhase.idle);
        ref.invalidate(storageUsageProvider);
        ref.invalidate(offlineIdsProvider);
      }
    }
  }

  Future<void> syncNow({bool repair = false}) async {
    final session = ref.read(sessionProvider).value;
    if (state.busy || session == null || !session.isLoggedIn) return;
    final id = session.active!.id;
    final db = ref.read(cacheDbProvider);
    final run = ref;
    final token = CancelToken();
    final unregister = run.onDispose(token.cancel);
    state = const SyncProgress(SyncPhase.running);
    StreamSubscription<bool>? wifiSubscription;
    var phase = SyncPhase.complete;
    Object? error;
    try {
      await db.log(id, 'info', 'running');
      if (!run.mounted) return;
      invalidateMetadata(ref.invalidate);
      await Future.wait([
        _check(ref.read(statisticsProvider.future)),
        _check(ref.read(savedViewsProvider.future), optional: true),
        _check(ref.read(customFieldsProvider.future), optional: true),
        for (final kind in LabelKind.values) _check(ref.read(labelsProvider(kind).future), optional: true),
      ]);
      if (!run.mounted) return;
      final settings = ref.read(appSettingsProvider);
      if (settings.offlineEnabled) {
        // Stop an in-flight transfer if a device roams from Wi-Fi to cellular.
        // On cellular at startup we can still reconcile metadata and deletions.
        if (settings.offlineWifiOnly) {
          var connected = await ref.read(wifiProvider)();
          if (!run.mounted) return;
          wifiSubscription = ref.read(wifiChangesProvider).listen((wifi) {
            if (connected && !wifi && run.mounted && ref.read(appSettingsProvider).offlineWifiOnly) {
              token.cancel(SyncPhase.wifiRequired);
            }
            connected = wifi;
          }, onError: token.cancel);
        }
        phase = await _syncFiles(session.client!, id, db, token, repair);
      }
    } catch (e) {
      phase = SyncPhase.failed;
      error = e;
    } finally {
      await wifiSubscription?.cancel();
      if (run.mounted) {
        if (token.cancelError?.error == SyncPhase.wifiRequired) {
          phase = SyncPhase.wifiRequired;
          error = null;
        }
        try {
          // Store only stable event codes. The log viewer localizes them.
          await db.log(id, error == null ? 'info' : 'error', phase.name);
        } catch (e) {
          phase = SyncPhase.failed;
          error ??= e;
        }
        if (run.mounted) {
          unregister();
          state = SyncProgress(phase, checked: state.checked, total: state.total, error: error);
          ref.invalidate(storageUsageProvider);
          ref.invalidate(offlineIdsProvider);
        }
      }
    }
  }

  Future<void> _check(Future<Cached<Object?>> future, {bool optional = false}) async {
    try {
      final result = await future;
      if (result.fromCache) throw result.error ?? ApiException(ApiErrorKind.network);
    } on ApiException catch (e) {
      if (!optional || e.kind != ApiErrorKind.forbidden) rethrow;
    }
  }

  Future<SyncPhase> _syncFiles(PaperlessClient client, String id, CacheDb db, CancelToken token, bool repair) async {
    final root = await ref.read(offlineRootProvider)();
    final dir = offlineDirectory(root, id);
    final existing = {for (final item in await db.offlineDocs(id)) item.docId: item};
    if (token.isCancelled) return SyncPhase.idle;
    if (!repair && !ref.read(appSettingsProvider).offlineAutoDownload && existing.isEmpty) return SyncPhase.complete;
    await dir.create(recursive: true);
    final seen = <int>{};
    var page = 1;
    int? expectedCount;
    var wifiRequired = false;
    Object? failure;
    while (!token.isCancelled) {
      final result = await client.offlineMetadata(page: page++, cancelToken: token);
      expectedCount ??= result.count;
      if (result.count != expectedCount || seen.length + result.results.length > expectedCount) {
        throw ApiException(ApiErrorKind.server);
      }
      for (final doc in result.results) {
        if (token.isCancelled) return SyncPhase.idle;
        if (doc.id <= 0 || !seen.add(doc.id)) throw ApiException(ApiErrorKind.server);
        var old = existing.remove(doc.id);
        // The user may have removed the offline copy while this sync was running.
        if (old != null && await db.offline(id, doc.id) == null) old = null;
        final modified = doc.modified?.toUtc().toIso8601String();
        final settings = ref.read(appSettingsProvider);
        if (!settings.offlineEnabled) return SyncPhase.idle;
        if (old != null || repair || settings.offlineAutoDownload) {
          try {
            final intact =
                old != null &&
                old.modified == modified &&
                old.size > 0 &&
                (await File(old.path).stat()).size == old.size;
            if (!intact && settings.offlineWifiOnly && !(await ref.read(wifiProvider)())) {
              wifiRequired = true;
            } else {
              if (!intact) await _download(client, doc, old, dir, db, id, modified, token);
              if (token.isCancelled) return SyncPhase.idle;
              await db.put(id, offlineKey(doc.id), doc.toJson()..remove('content'));
            }
          } on ApiException catch (e) {
            if (e.kind == ApiErrorKind.network || e.kind == ApiErrorKind.unauthorized || token.isCancelled) rethrow;
            failure ??= e;
          }
        }
        if (!token.isCancelled) state = SyncProgress(SyncPhase.running, checked: seen.length, total: result.count);
      }
      if (!result.hasMore) {
        // Never prune against a partial or changing server listing.
        if (seen.length != result.count) throw ApiException(ApiErrorKind.server);
        break;
      }
      if (result.results.isEmpty) throw ApiException(ApiErrorKind.server);
    }
    if (token.isCancelled || !ref.read(appSettingsProvider).offlineEnabled) return SyncPhase.idle;
    for (final old in existing.values) {
      if (token.isCancelled) return SyncPhase.idle;
      await _removeFile(dir, old.path);
      await db.removeOffline(id, old.docId);
      await db.raw.delete('kv_cache', where: 'account_id = ? AND key = ?', whereArgs: [id, offlineKey(old.docId)]);
    }
    if (failure != null) throw failure;
    return wifiRequired ? SyncPhase.wifiRequired : SyncPhase.complete;
  }

  /// "Keep offline" for one document: download it now (also on cellular, the user asked for it) and turn offline
  /// storage on if it was off. Later syncs keep the copy up to date and remove it when the document is deleted.
  Future<void> keepOffline(Document doc) async {
    final session = ref.read(sessionProvider).value;
    final client = session?.client;
    if (session == null || !session.isLoggedIn || client == null) throw ApiException(ApiErrorKind.unauthorized);
    final id = session.active!.id;
    final db = ref.read(cacheDbProvider);
    if (!ref.read(appSettingsProvider).offlineEnabled) {
      await ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(offlineEnabled: true));
    }
    final dir = offlineDirectory(await ref.read(offlineRootProvider)(), id);
    await dir.create(recursive: true);
    final modified = doc.modified?.toUtc().toIso8601String();
    await _download(client, doc, await db.offline(id, doc.id), dir, db, id, modified, CancelToken());
    await db.put(id, offlineKey(doc.id), doc.toJson()..remove('content'));
    if (ref.mounted) {
      ref.invalidate(offlineIdsProvider);
      ref.invalidate(storageUsageProvider);
    }
  }

  /// Delete the offline copy of one document. With automatic downloads on, the next sync fetches it again.
  Future<void> dropOffline(int docId) async {
    final id = ref.read(activeAccountProvider).id;
    final db = ref.read(cacheDbProvider);
    final old = await db.offline(id, docId);
    if (old != null) await _removeFile(offlineDirectory(await ref.read(offlineRootProvider)(), id), old.path);
    await db.removeOffline(id, docId);
    await db.raw.delete('kv_cache', where: 'account_id = ? AND key = ?', whereArgs: [id, offlineKey(docId)]);
    if (ref.mounted) {
      ref.invalidate(offlineIdsProvider);
      ref.invalidate(storageUsageProvider);
    }
  }

  Future<void> _download(
    PaperlessClient client,
    Document doc,
    OfflineDoc? old,
    Directory dir,
    CacheDb db,
    String id,
    String? modified,
    CancelToken token,
  ) async {
    final partial = File(p.join(dir.path, '.${doc.id}-${DateTime.now().microsecondsSinceEpoch}.part'));
    try {
      final name = await client.downloadDocument(doc.id, partial.path, cancelToken: token);
      if (token.isCancelled) return;
      final size = await partial.length();
      if (size == 0) throw ApiException(ApiErrorKind.server);
      final ext = p.extension(name ?? doc.archivedFileName ?? doc.originalFileName ?? '').toLowerCase();
      final safe = RegExp(r'^\.[a-z0-9]{1,12}$').hasMatch(ext) ? ext : (doc.isPdf ? '.pdf' : '.bin');
      final path = p.join(dir.path, '${doc.id}$safe');
      await partial.rename(path);
      await db.putOffline(id, doc.id, path, size, modified);
      if (old != null && old.path != path) await _removeFile(dir, old.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> _removeFile(Directory dir, String path) async {
    final file = File(path);
    if (p.equals(p.dirname(path), dir.path) && await file.exists()) await file.delete();
  }
}

/// One timer per logged-in shell. Changing unrelated preferences must not
/// restart it or trigger another startup sync.
class SyncScheduler extends ConsumerStatefulWidget {
  const SyncScheduler({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<SyncScheduler> createState() => _SyncSchedulerState();
}

class _SyncSchedulerState extends ConsumerState<SyncScheduler> {
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;
  String? _started;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _schedule, onInactive: _stop);
    WidgetsBinding.instance.addPostFrameCallback((_) => _schedule());
  }

  void _stop() => _timer?.cancel();

  void _schedule() {
    if (!mounted) return;
    _stop();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final id = ref.read(sessionProvider).value?.active?.id;
    if (id == null) return;
    final settings = ref.read(appSettingsProvider);
    if (_started != id) {
      _started = id;
      if (settings.autoSyncOnStart) _sync();
    }
    if (settings.syncIntervalMinutes > 0) {
      _timer = Timer.periodic(Duration(minutes: settings.syncIntervalMinutes), (_) => _sync());
    }
  }

  void _sync() => unawaited(ref.read(syncServiceProvider.notifier).syncNow());

  @override
  Widget build(BuildContext context) {
    ref.listen(appSettingsProvider.select((s) => s.syncIntervalMinutes), (_, _) => _schedule());
    ref.listen(
      sessionProvider.select((s) => s.value?.active?.id),
      (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) => _schedule()),
    );
    return widget.child;
  }

  @override
  void dispose() {
    _stop();
    _lifecycle.dispose();
    super.dispose();
  }
}
