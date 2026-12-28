import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/document_query.dart';
import '../../core/data/repository.dart';
import '../../core/storage/app_settings.dart';
import '../../core/storage/cache_db.dart';
import '../../core/storage/offline_ids.dart';
import '../../core/storage/offline_views.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/document_thumbnail.dart';
import '../sync/offline_storage.dart';
import '../sync/sync_service.dart';
import 'settings_rows.dart';
import 'trash_screen.dart';

class SyncCard extends ConsumerWidget {
  const SyncCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return ExpandableSectionCard(
      icon: Icons.sync,
      title: l.settingsSync,
      summary: l.settingsSyncHint,
      children: const [_SyncControls()],
    );
  }
}

class _SyncControls extends ConsumerWidget {
  const _SyncControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final s = ref.watch(appSettingsProvider);
    final id = ref.watch(activeAccountProvider).id;
    final usage = ref.watch(storageUsageProvider);
    final progress = ref.watch(syncServiceProvider);
    final sync = ref.read(syncServiceProvider.notifier);
    final busy = progress.busy;
    void update(AppSettings Function(AppSettings) change) =>
        runAction(context, () => ref.read(appSettingsProvider.notifier).update(change));
    void maintain(Future<void> Function() task) => runAction(context, () => sync.maintain(task));
    return Column(
      children: [
        heading(l.settingsSyncHeader),
        ...separated([
          toggle(
            Icons.autorenew,
            l.settingsSyncAutoStart,
            s.autoSyncOnStart,
            (v) => update((s) => s.copyWith(autoSyncOnStart: v)),
            hint: l.settingsStartHint,
          ),
          choice(context, Icons.timer_outlined, l.settingsSyncInterval, s.syncIntervalMinutes, {
            0: l.settingsIntervalOff,
            for (final m in [5, 15, 30, 60]) m: l.settingsMinutes('$m'),
          }, (v) => update((s) => s.copyWith(syncIntervalMinutes: v))),
          setting(
            Icons.refresh,
            l.settingsSyncNow,
            hint: switch (progress.phase) {
              SyncPhase.idle => l.settingsSyncNowHint,
              SyncPhase.maintenance => l.settingsStorageBusy,
              SyncPhase.running when progress.total > 0 => l.settingsProgress(
                '${progress.checked}',
                '${progress.total}',
              ),
              SyncPhase.failed => errorMessage(context, progress.error!),
              _ => _event(context, progress.phase.name),
            },
            tap: busy ? null : () => sync.syncNow(),
          ),
          if (busy)
            LinearProgressIndicator(value: progress.total > 0 ? (progress.checked / progress.total).clamp(0, 1) : null),
          setting(
            Icons.history,
            l.settingsSyncLogs,
            hint: l.settingsSyncLogHint,
            tap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncLogScreen())),
          ),
        ]),
        heading(l.settingsOffline),
        ...separated([
          toggle(
            Icons.offline_pin_outlined,
            l.settingsOfflineEnable,
            s.offlineEnabled,
            (v) => update((s) => s.copyWith(offlineEnabled: v)),
            hint: l.settingsOfflineHint,
          ),
          if (s.offlineEnabled) ...[
            toggle(
              Icons.cloud_download_outlined,
              l.settingsDownloadAll,
              s.offlineAutoDownload,
              (v) => update((s) => s.copyWith(offlineAutoDownload: v)),
              hint: l.settingsDownloadAllHint,
            ),
            const _OfflineViewsRow(),
            const _OfflineDocsRow(),
            toggle(
              Icons.wifi,
              l.settingsOfflineWifiOnly,
              s.offlineWifiOnly,
              (v) => update((s) => s.copyWith(offlineWifiOnly: v)),
              hint: l.settingsWifiHint,
            ),
          ],
          setting(
            Icons.storage_outlined,
            l.settingsStorageUsed,
            hint: usage.when(data: formatBytes, loading: () => l.loading, error: (_, _) => l.errorUnknown),
            trailing: IconButton(
              tooltip: l.actionRefresh,
              onPressed: busy ? null : () => ref.invalidate(storageUsageProvider),
              icon: const Icon(Icons.refresh),
            ),
          ),
          if (s.offlineEnabled)
            setting(
              Icons.download_outlined,
              l.settingsRepair,
              hint: l.settingsRepairHint,
              tap: busy
                  ? null
                  : () async {
                      final ok = await confirmDialog(
                        context,
                        title: l.settingsRepair,
                        message: l.settingsRepairConfirm,
                        confirmLabel: l.actionContinue,
                      );
                      if (ok && context.mounted && id == ref.read(activeAccountProvider).id) {
                        await sync.syncNow(repair: true);
                      }
                    },
            ),
        ]),
        heading(l.homeStorage),
        ...separated([
          setting(
            Icons.cleaning_services_outlined,
            l.settingsClearCache,
            hint: l.settingsClearHint,
            tap: busy
                ? null
                : () => maintain(() async {
                    await ThumbnailCache.clear(accountId: id);
                    if (context.mounted) showSnack(context, l.settingsCleared);
                  }),
          ),
          setting(
            Icons.archive_outlined,
            l.settingsExportOffline,
            hint: l.settingsExportHint,
            tap: busy ? null : () => maintain(() => _export(context, ref.read(cacheDbProvider), id)),
          ),
          setting(
            Icons.delete_sweep_outlined,
            l.settingsDeleteLocal,
            hint: l.settingsDeleteHint,
            tap: busy
                ? null
                : () async {
                    final ok = await confirmDialog(
                      context,
                      title: l.settingsDeleteLocalConfirmTitle,
                      message: l.settingsDeleteLocalConfirmMessage,
                      confirmLabel: l.actionDelete,
                      destructive: true,
                    );
                    if (!ok || !context.mounted || id != ref.read(activeAccountProvider).id) return;
                    maintain(() async {
                      await clearLocalData(ref.read(cacheDbProvider), await ref.read(offlineRootProvider)(), id);
                      if (context.mounted) showSnack(context, l.settingsDeleted);
                    });
                  },
          ),
        ]),
        heading(l.settingsContentManage),
        setting(
          Icons.delete_outline,
          l.settingsTrash,
          hint: l.settingsTrashHint,
          tap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TrashScreen())),
        ),
      ],
    );
  }

  Future<void> _export(BuildContext context, CacheDb db, String id) async {
    final l = context.l10n;
    final dir = await (await getTemporaryDirectory()).createTemp('paperdeck-export-');
    try {
      const name = 'paperdeck.zip';
      final file = File(p.join(dir.path, name));
      final count = await writeOfflineZip(db, id, file);
      if (!context.mounted) return;
      if (count == 0) {
        showSnack(context, l.settingsExportEmpty);
        return;
      }
      const mime = 'application/zip';
      if (FilePicker.supportsSaveFileFromStream) {
        final uri = await FilePicker.saveFileFromStream(
          fileName: name,
          mimeType: mime,
          data: file.openRead().map((bytes) => Uint8List.fromList(bytes)),
        );
        if (uri != null && context.mounted) showSnack(context, l.settingsExportDone);
      } else {
        // Share from disk on iOS so large archives never cross a channel as bytes.
        final box = context.findRenderObject()! as RenderBox;
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: mime)],
            sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
          ),
        );
      }
    } on MissingOfflineFile {
      if (context.mounted) showSnack(context, l.settingsExportMissing);
    } finally {
      await dir.delete(recursive: true);
    }
  }
}

String _event(BuildContext context, String code) {
  final l = context.l10n;
  return switch (code) {
    'idle' => l.settingsSyncStopped,
    'running' => l.settingsRunning,
    'complete' => l.settingsComplete,
    'failed' => l.settingsFailed,
    'wifiRequired' => l.settingsWifiRequired,
    _ => code,
  };
}

final _logs = FutureProvider.autoDispose((ref) {
  ref.watch(syncServiceProvider.select((p) => p.phase));
  return ref.watch(cacheDbProvider).logs(ref.watch(activeAccountProvider).id);
});

class SyncLogScreen extends ConsumerWidget {
  const SyncLogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final fmt = DateFormat.yMd(Localizations.localeOf(context).toString()).add_Hms();
    return Scaffold(
      appBar: AppBar(
        title: Text(l.settingsSyncLogs),
        actions: [
          IconButton(tooltip: l.actionRefresh, onPressed: () => ref.invalidate(_logs), icon: const Icon(Icons.refresh)),
        ],
      ),
      body: SafeArea(
        child: AsyncView(
          value: ref.watch(_logs),
          onRetry: () => ref.invalidate(_logs),
          data: (rows) => rows.isEmpty
              ? EmptyState(icon: Icons.history, title: l.settingsLogEmpty)
              : RefreshIndicator(
                  onRefresh: () async {
                    try {
                      ref.invalidate(_logs);
                      await ref.read(_logs.future);
                    } catch (_) {
                      // AsyncView shows the error.
                    }
                  },
                  child: ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: rows.length,
                    itemBuilder: (_, index) {
                      final row = rows[index];
                      return ListTile(
                        leading: row['level'] == 'error'
                            ? Icon(Icons.error_outline, color: context.colors.error)
                            : const Icon(Icons.sync),
                        title: Text(_event(context, row['message'] as String)),
                        subtitle: Text(fmt.format(DateTime.fromMillisecondsSinceEpoch(row['at'] as int))),
                      );
                    },
                  ),
                ),
        ),
      ),
    );
  }
}

class _OfflineViewsRow extends ConsumerWidget {
  const _OfflineViewsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final count = ref.watch(offlineViewsProvider).length;
    return setting(
      Icons.bookmarks_outlined,
      l.settingsOfflineViews,
      hint: l.settingsOfflineViewsHint(count),
      tap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const OfflineViewsScreen())),
    );
  }
}

/// Pick the saved views whose documents stay on this device. Leaving the screen after a change starts a sync.
class OfflineViewsScreen extends ConsumerStatefulWidget {
  const OfflineViewsScreen({super.key});

  @override
  ConsumerState<OfflineViewsScreen> createState() => _OfflineViewsScreenState();
}

class _OfflineViewsScreenState extends ConsumerState<OfflineViewsScreen> {
  late final Set<int> _initial;

  @override
  void initState() {
    super.initState();
    _initial = {...ref.read(offlineViewsProvider)};
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final selected = ref.watch(offlineViewsProvider);
    final views = ref.watch(savedViewsProvider);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        final now = ref.read(offlineViewsProvider);
        if (didPop && (now.length != _initial.length || !now.containsAll(_initial))) {
          ref.read(syncServiceProvider.notifier).syncNow();
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(l.settingsOfflineViews)),
        body: AsyncView(
          value: views,
          onRetry: () => ref.invalidate(savedViewsProvider),
          data: (cached) {
            final list = [...cached.data]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
            return ListView(
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text(l.settingsOfflineViewsInfo)),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(l.settingsOfflineViewsEmpty, textAlign: TextAlign.center),
                  ),
                for (final view in list)
                  Builder(
                    builder: (context) {
                      final unsupported = <int>[];
                      DocumentQuery.fromSavedView(view, unsupported: unsupported);
                      return CheckboxListTile(
                        secondary: const Icon(Icons.bookmark_outline),
                        title: Text(view.name),
                        subtitle: unsupported.isEmpty ? null : Text(l.settingsOfflineViewsUnsupported),
                        value: selected.contains(view.id),
                        onChanged: (v) => runAction(
                          context,
                          () => ref.read(offlineViewsProvider.notifier).toggle(view.id, v ?? false),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

final _offlineDocsProvider = FutureProvider.autoDispose<List<(OfflineDoc, String)>>((ref) async {
  ref.watch(offlineIdsProvider);
  final id = ref.watch(activeAccountProvider).id;
  final db = ref.watch(cacheDbProvider);
  final docs = await db.offlineDocs(id);
  final out = <(OfflineDoc, String)>[];
  for (final doc in docs) {
    final meta = (await db.get(id, offlineKey(doc.docId)))?.value;
    final title = meta is Map && meta['title'] is String ? meta['title'] as String : '#${doc.docId}';
    out.add((doc, title));
  }
  out.sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
  return out;
});

class _OfflineDocsRow extends ConsumerWidget {
  const _OfflineDocsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final docs = ref.watch(_offlineDocsProvider);
    return setting(
      Icons.offline_pin_outlined,
      l.settingsOfflineDocs,
      hint: docs.when(
        data: (d) => l.settingsOfflineDocsHint(d.length, formatBytes(d.fold(0, (sum, e) => sum + e.$1.size))),
        loading: () => l.loading,
        error: (_, _) => l.errorUnknown,
      ),
      tap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const OfflineDocsScreen())),
    );
  }
}

/// Documents kept on this device, with their size; open or remove each one.
class OfflineDocsScreen extends ConsumerWidget {
  const OfflineDocsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final value = ref.watch(_offlineDocsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.settingsOfflineDocs)),
      body: AsyncView(
        value: value,
        onRetry: () => ref.invalidate(_offlineDocsProvider),
        data: (docs) => docs.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(l.settingsOfflineDocsEmpty, textAlign: TextAlign.center),
                ),
              )
            : ListView(
                children: [
                  for (final (doc, title) in docs)
                    ListTile(
                      leading: const Icon(Icons.offline_pin),
                      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        doc.viaView ? '${formatBytes(doc.size)} · ${l.settingsOfflineViewCopy}' : formatBytes(doc.size),
                      ),
                      onTap: () => context.push(Routes.document(doc.docId)),
                      trailing: IconButton(
                        tooltip: l.docsRemoveOffline,
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => runAction(context, () async {
                          await ref.read(syncServiceProvider.notifier).dropOffline(doc.docId);
                          if (context.mounted) showSnack(context, l.docsRemovedOffline);
                        }),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
