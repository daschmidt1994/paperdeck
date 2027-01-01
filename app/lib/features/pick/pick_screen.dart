import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';
import 'package:uuid/uuid.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/storage/app_settings.dart';
import '../../core/storage/cache_db.dart';
import '../../core/widgets/common.dart';
import '../documents/document_files.dart';
import '../documents/document_results.dart';
import '../documents_provider/picker_roots.dart';
import '../security/app_lock.dart';
import '../upload/add_document_review.dart';
import '../upload/upload_controller.dart';
import '../upload/upload_form.dart';
import '../upload/upload_queue.dart';
import '../widget/widget_launch.dart';
import 'pick_bridge.dart';
import 'picked_files.dart';

/// How long the hand-over waits for a new scan to reach the server before leaving it to the upload queue.
const pickUploadTimeout = Duration(seconds: 30);

/// Which version of [doc] the caller gets: the archived PDF by default, the original when only that type is
/// accepted, null when neither is.
({String mimeType, bool original})? pickVersion(Document doc, PickRequest request) {
  final normal = doc.isPdf ? 'application/pdf' : doc.mimeType ?? 'application/octet-stream';
  if (request.accepts(normal)) return (mimeType: normal, original: false);
  final original = doc.mimeType;
  if (original != null && request.accepts(original)) return (mimeType: original, original: true);
  return null;
}

enum _Work { download, prepare, upload }

/// What another app's file chooser opens: search the archive or scan, and hand one (or more) files back.
class PickScreen extends ConsumerStatefulWidget {
  const PickScreen({super.key});

  @override
  ConsumerState<PickScreen> createState() => _PickScreenState();
}

class _PickScreenState extends ConsumerState<PickScreen> {
  final _input = TextEditingController();
  final _selected = <int, Document>{};
  Timer? _debounce;
  String _text = '';
  _Work? _work;
  double? _progress;

  /// Cancels the running download or upload.
  CancelToken? _token;

  PickRequest get _request => ref.read(pickRequestProvider) ?? const PickRequest();

  /// Scans from earlier picks, offered again in case the caller lost them (see [recentScans]).
  List<RecentScan> _recent = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadRecent());
  }

  Future<void> _loadRecent() async {
    try {
      final scans = await recentScans(await ref.read(pickCacheDirectoryProvider)());
      if (mounted) setState(() => _recent = scans);
    } catch (_) {
      // Nothing to offer.
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _token?.cancel();
    _input.dispose();
    super.dispose();
  }

  void _search(String text) {
    _debounce?.cancel();
    setState(() => _text = text.trim());
  }

  Future<void> _cancel() => ref.read(pickBridgeProvider).cancel();

  Future<PickedDirectory> _directory({bool scan = false}) async =>
      PickedDirectory.create(await ref.read(pickCacheDirectoryProvider)(), scan: scan);

  void _show(_Work? work) {
    if (!mounted) return;
    setState(() {
      _work = work;
      _progress = null;
    });
  }

  /// Never hand out a document from behind the app lock (the user may have left and come back meanwhile).
  Future<void> _deliver(List<PickedFile> files) async {
    await untilUncovered(ref.read(appLockCoverProvider), () => mounted);
    if (!mounted) return;
    await ref.read(pickBridgeProvider).finish(files);
  }

  Future<void> _pick(List<Document> documents) async {
    if (_work != null || documents.isEmpty) return;
    FocusScope.of(context).unfocus();
    final request = _request;
    final source = DocumentFiles(ref);
    final token = _token = CancelToken();
    _show(_Work.download);
    try {
      final directory = await _directory();
      final files = <PickedFile>[];
      for (final doc in documents) {
        final version = pickVersion(doc, request);
        if (version == null) continue;
        final file = await source.file(
          doc,
          original: version.original,
          forPreview: true, // An offline copy is used in place; it is copied below anyway.
          token: token,
          progress: (received, total) {
            if (mounted && total > 0 && !token.isCancelled) setState(() => _progress = received / total);
          },
        );
        if (!mounted || token.isCancelled) return;
        files.add(
          await directory.copy(file, title: doc.title, mimeType: version.mimeType, fileName: doc.originalFileName),
        );
      }
      if (!mounted || token.isCancelled || files.isEmpty) return;
      await _deliver(files);
    } catch (e) {
      if (mounted && !token.isCancelled) showErrorSnack(context, e);
    } finally {
      await source.release();
      _show(null);
    }
  }

  /// Scan, keep it in Paperless (through the upload queue) and hand the same file to the caller.
  Future<void> _scan() async {
    if (_work != null) return;
    FocusScope.of(context).unfocus();
    final request = _request;
    final settings = ref.read(appSettingsProvider);
    final List<UploadFile> scans;
    // The camera needs a lot of memory; Android stops background apps (like the waiting caller) to get it.
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    try {
      final pages = await scanPages(context);
      if (!mounted || pages.isEmpty) return;
      scans =
          await Navigator.push<List<UploadFile>>(
            context,
            MaterialPageRoute(
              builder: (_) => ScanReview(
                pages: pages,
                asPdf: request.accepts('application/pdf'),
                mode: settings.scanMode,
                trim: settings.scanTrimBorders,
              ),
            ),
          ) ??
          [];
    } finally {
      try {
        await CunningDocumentScanner.cleanCache();
      } catch (_) {
        // Native caches may already have been reclaimed.
      }
    }
    if (!mounted || scans.isEmpty) return;
    final single = !request.allowMultiple && scans.length > 1;
    if (single &&
        !await confirmDialog(
          context,
          title: context.l10n.pickFirstPageTitle,
          message: context.l10n.pickFirstPageMessage,
          confirmLabel: context.l10n.actionContinue,
        )) {
      return;
    }
    if (!mounted) return;
    var metadata = const UploadMetadata();
    if (settings.uploadOpenEditor) {
      final edited = await Navigator.push<UploadMetadata>(
        context,
        MaterialPageRoute(builder: (_) => UploadForm(files: scans)),
      );
      if (edited == null || !mounted) return;
      metadata = edited;
    }
    _show(_Work.prepare);
    try {
      final queue = ref.read(uploadQueueProvider);
      final directory = await _directory(scan: true);
      final ids = <String>[];
      final files = <PickedFile>[];
      for (final scan in scans) {
        final bytes = await scan.read();
        // Stored before anything else: from here on the scan reaches Paperless even if this screen goes away.
        final id = const Uuid().v4();
        await queue.save(id, scan.name, bytes, metadata);
        ids.add(id);
        if (files.isEmpty || !single) {
          files.add(
            await directory.write(
              bytes,
              title: metadata.title ?? scan.title,
              mimeType: lookupMimeType(scan.name) ?? 'application/pdf',
            ),
          );
        }
      }
      if (!mounted) return;
      // The scan is now also in Android's file picker.
      unawaited(ref.read(pickerRootsChangedProvider)().catchError((_) {}));
      await _upload(queue, ids);
      if (!mounted) return;
      await _deliver(files);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      _show(null);
    }
  }

  /// One direct attempt, so the scan is usually on the server before this engine is torn down. Whatever does not
  /// make it (offline, slow, "don't wait") stays queued and is sent the next time Paperdeck runs. The shared upload
  /// controller is not used here on purpose: it would drain the whole queue next to the main app.
  Future<void> _upload(UploadQueue queue, List<String> ids) async {
    final client = ref.read(clientProvider);
    try {
      final types = await ref.read(connectivityProvider).checkConnectivity();
      if (types.every((type) => type == ConnectivityResult.none)) return;
    } catch (_) {
      // Unknown network state: the request itself tells.
    }
    if (!mounted) return;
    final token = _token = CancelToken();
    final timeout = Timer(pickUploadTimeout, token.cancel);
    _show(_Work.upload);
    try {
      for (final id in ids) {
        if (token.isCancelled) return;
        final QueuedUpload? item = await queue.find(id);
        if (item == null) continue;
        final metadata = UploadMetadata.fromJson(item.metadata);
        final source = queue.source(item);
        try {
          await client.uploadDocument(
            bytes: await source.read(),
            fileName: item.name,
            title: metadata.title ?? source.title,
            created: metadata.created,
            correspondent: metadata.correspondent,
            documentType: metadata.documentType,
            storagePath: metadata.storagePath,
            tags: metadata.tags,
            archiveSerialNumber: metadata.archiveSerialNumber,
            customFields: metadata.customFields,
            cancelToken: token,
            onProgress: (sent, total) {
              if (mounted && total > 0 && !token.isCancelled) setState(() => _progress = sent / total);
            },
          );
          await queue.remove(item);
        } on ApiException catch (e) {
          if (token.isCancelled || e.isOfflineError || e.kind == ApiErrorKind.cancelled) return;
          // Rejected by the server: listed under "Tasks" as failed, the caller still gets the file.
          await queue.mark(item, e.firstMessage ?? '');
        }
      }
    } finally {
      timeout.cancel();
    }
  }

  void _toggle(Document doc) {
    setState(() {
      if (_selected.remove(doc.id) == null) _selected[doc.id] = doc;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final request = ref.watch(pickRequestProvider) ?? const PickRequest();
    final loggedIn = ref.watch(sessionProvider).value?.isLoggedIn ?? false;
    final busy = _work != null;
    final canScan = request.accepts('application/pdf') || request.accepts('image/jpeg');
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (busy) {
          _token?.cancel();
        } else if (_selected.isNotEmpty) {
          setState(_selected.clear);
        } else {
          unawaited(_cancel());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: l.actionCancel,
            icon: const Icon(Icons.close),
            // While busy, the button below the progress indicator is the way out.
            onPressed: busy ? null : _cancel,
          ),
          title: Text(l.pickTitle),
        ),
        body: SafeArea(
          child: !loggedIn
              ? EmptyState(
                  icon: Icons.login,
                  title: l.pickLoginTitle,
                  message: l.pickLoginMessage,
                  action: FilledButton(onPressed: () => context.go(Routes.login), child: Text(l.pickLogin)),
                )
              : busy
              ? _progressView(context)
              : _list(context, request),
        ),
        bottomNavigationBar: !loggedIn || busy || (!canScan && _selected.isEmpty)
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    spacing: 12,
                    children: [
                      if (canScan)
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: _scan,
                            icon: const Icon(Icons.document_scanner_outlined),
                            label: Text(l.pickScan),
                          ),
                        ),
                      if (_selected.isNotEmpty)
                        Expanded(
                          child: FilledButton(
                            onPressed: () => _pick(_selected.values.toList()),
                            child: Text(l.pickUseSelected(_selected.length)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _progressView(BuildContext context) {
    final l = context.l10n;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(value: _progress),
            const SizedBox(height: 16),
            Text(switch (_work) {
              _Work.upload => l.pickUploading,
              _Work.download => l.pickDownloading,
              _ => l.uploadPrepare,
            }, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            if (_work == _Work.download)
              TextButton(onPressed: () => _token?.cancel(), child: Text(l.actionCancel))
            else if (_work == _Work.upload)
              TextButton(onPressed: () => _token?.cancel(), child: Text(l.pickDoNotWait)),
          ],
        ),
      ),
    );
  }

  List<Widget> _recentScans(BuildContext context, PickRequest request) {
    final scans = [
      for (final scan in _recent)
        if (request.accepts(scan.file.mimeType)) scan,
    ];
    if (scans.isEmpty) return const [];
    final l = context.l10n;
    final time = MaterialLocalizations.of(context);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
        child: Text(l.pickRecentScans, style: context.text.titleSmall),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 2, 18, 0),
        child: Text(
          l.pickRecentScansHint,
          style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
        ),
      ),
      for (final scan in scans)
        ListTile(
          leading: const Icon(Icons.document_scanner_outlined),
          title: Text(scan.file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(time.formatTimeOfDay(TimeOfDay.fromDateTime(scan.modified))),
          onTap: () => unawaited(_deliver([scan.file])),
        ),
      const Divider(height: 1),
    ];
  }

  Widget _list(BuildContext context, PickRequest request) {
    final l = context.l10n;
    final settings = ref.watch(appSettingsProvider);
    final hint = [
      if (!request.acceptsEverything) l.pickRestricted,
      if (request.allowMultiple) l.pickMultipleHint,
    ].join(' ');
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: SearchBar(
            controller: _input,
            hintText: l.docsSearchHint,
            leading: const Icon(Icons.search),
            textInputAction: TextInputAction.search,
            onSubmitted: _search,
            onChanged: (value) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 350), () => _search(value));
            },
            trailing: [
              ValueListenableBuilder(
                valueListenable: _input,
                builder: (_, value, _) => value.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: l.docsClear,
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _input.clear();
                          _search('');
                        },
                      ),
              ),
            ],
          ),
        ),
        if (hint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(hint, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
          ),
        // Hidden while searching or typing, so the results keep their room.
        if (_text.isEmpty && MediaQuery.viewInsetsOf(context).bottom == 0) ..._recentScans(context, request),
        Expanded(
          child: DocumentResults(
            query: DocumentQuery(text: _text, sortField: settings.sortField, sortReverse: settings.sortReverse),
            mode: settings.viewMode,
            hero: false,
            quickEdit: false,
            selected: _selected.keys.toSet(),
            enabled: (doc) => pickVersion(doc, request) != null,
            onLongPress: request.allowMultiple ? _toggle : null,
            onTap: (doc) => _selected.isEmpty ? unawaited(_pick([doc])) : _toggle(doc),
          ),
        ),
      ],
    );
  }
}
