import '../reminders/document_reminder.dart';

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/document_thumbnail.dart';
import '../pages/page_actions.dart';
import '../pages/page_support.dart';
import 'document_files.dart';
import 'document_preview.dart';
import 'document_results.dart';
import 'document_tabs.dart';
import 'edit_document_screen.dart';
import '../payment/payment_screen.dart';
import '../sharelinks/share_links_sheet.dart';
import '../../core/storage/offline_ids.dart';
import '../sync/sync_service.dart';
import 'quick_edit_sheet.dart';

final _detail = FutureProvider.autoDispose.family<Cached<Document>, int>((ref, id) async {
  final client = ref.watch(clientProvider);
  final account = ref.watch(activeAccountProvider);
  final db = ref.read(cacheDbProvider);
  try {
    return await cachedFetch(
      ref,
      key: 'doc.$id.detail',
      fetch: () => client.document(id),
      encode: (doc) => doc.toJson(),
      decode: (v) => Document.fromJson(v as Map<String, dynamic>),
    );
  } on ApiException catch (e) {
    if (!e.isOfflineError) rethrow;
    // A background sync may have downloaded the document before it was ever opened.
    final offline = await db.offline(account.id, id);
    if (offline == null || !await File(offline.path).exists()) rethrow;
    final header = await File(offline.path).openRead(0, 5).expand((chunk) => chunk).toList();
    final pdf = String.fromCharCodes(header) == '%PDF-';
    return Cached(
      Document(
        id: id,
        title: '#$id',
        mimeType: pdf ? 'application/pdf' : null,
        userCanChange: false,
        archivedFileName: pdf ? '$id.pdf' : null,
      ),
      fromCache: true,
      updatedAt: offline.downloadedAt,
    );
  }
}, retry: (_, _) => null);

class DocumentDetailScreen extends ConsumerStatefulWidget {
  const DocumentDetailScreen({super.key, required this.documentId, this.accountId, this.thumbnailVersion});
  final int documentId;
  final String? accountId;
  final String? thumbnailVersion;
  @override
  ConsumerState<DocumentDetailScreen> createState() => _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends ConsumerState<DocumentDetailScreen> {
  late Future<String> ready = prepareAccount();

  Future<String> prepareAccount() async {
    final session = await ref.read(sessionProvider.future);
    final target = widget.accountId ?? session.active?.id;
    if (!mounted || target == null || !session.accounts.any((a) => a.id == target)) {
      throw ApiException(ApiErrorKind.notFound);
    }
    if (session.active?.id != target) await ref.read(sessionProvider.notifier).switchTo(target);
    return target;
  }

  @override
  void didUpdateWidget(DocumentDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountId != widget.accountId) ready = prepareAccount();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final initialAccount = session.value?.active?.id;
    return FutureBuilder<String>(
      key: ObjectKey(ready),
      future: ready,
      initialData: widget.accountId == null || initialAccount == widget.accountId ? initialAccount : null,
      builder: (ctx, status) {
        if ((!status.hasData && !status.hasError) || session.isLoading) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (status.hasError || status.data != session.value?.active?.id) {
          return Scaffold(
            appBar: AppBar(),
            body: ErrorView(
              error: status.error ?? ApiException(ApiErrorKind.notFound),
              onRetry: () => setState(() => ready = prepareAccount()),
            ),
          );
        }
        return _Detail(
          key: ValueKey((status.data, widget.documentId)),
          id: widget.documentId,
          thumbnailVersion: widget.thumbnailVersion,
        );
      },
    );
  }
}

class _Detail extends ConsumerStatefulWidget {
  const _Detail({super.key, required this.id, this.thumbnailVersion});
  final String? thumbnailVersion;
  final int id;
  @override
  ConsumerState<_Detail> createState() => _DetailState();
}

enum _Action {
  edit,
  remind,
  delete,
  save,
  saveOriginal,
  share,
  shareOriginal,
  browser,
  pay,
  shareLinks,
  editPages,
  reprocess,
  keepOffline,
  removeOffline,
}

class _DetailState extends ConsumerState<_Detail> {
  bool busy = false;
  bool previewZoomed = false;
  void back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.documents);
    }
  }

  Future<void> perform(_Action action, Document doc) async {
    if (busy) return;
    final l = context.l10n;
    final files = DocumentFiles(ref);
    final account = ref.read(activeAccountProvider);
    setState(() => busy = true);
    try {
      switch (action) {
        case _Action.edit:
          final updated = await Navigator.push<Document>(
            context,
            MaterialPageRoute(builder: (_) => EditDocumentScreen(document: doc)),
          );
          if (mounted && updated != null) ref.invalidate(_detail(doc.id));
        case _Action.remind:
          await showRemindSheet(context, doc);
        case _Action.delete:
          if (!await confirmDialog(
                context,
                title: l.docsDeleteMessage(1),
                confirmLabel: l.actionDelete,
                destructive: true,
              ) ||
              !mounted) {
            return;
          }
          await files.client.deleteDocument(doc.id);
          if (!mounted) return;
          invalidateDocuments(ref);
          showSnack(context, l.docsDeleted);
          back();
        case _Action.save || _Action.saveOriginal:
          await files.save(doc, original: action == _Action.saveOriginal);
        case _Action.share || _Action.shareOriginal:
          await files.share(context, [doc], original: action == _Action.shareOriginal);
        case _Action.shareLinks:
          await showShareLinks(context, doc);
        // ---- pages feature
        case _Action.editPages:
          await editDocumentPages(
            context,
            ref,
            doc,
            onChanged: () {
              if (mounted) ref.invalidate(_detail(doc.id));
            },
            onOriginalDeleted: back,
          );
        case _Action.reprocess:
          await reprocessDocuments(
            context,
            ref,
            [doc.id],
            onChanged: () {
              if (mounted) ref.invalidate(_detail(doc.id));
            },
          );
        // ----
        case _Action.pay:
          await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => PaymentScreen(document: doc)));
        case _Action.keepOffline:
          await ref.read(syncServiceProvider.notifier).keepOffline(doc);
          if (mounted) showSnack(context, l.docsKeptOffline);
        case _Action.removeOffline:
          await ref.read(syncServiceProvider.notifier).dropOffline(doc.id);
          if (mounted) showSnack(context, l.docsRemovedOffline);
        case _Action.browser:
          final url = Uri.parse('${account.baseUrl}/documents/${doc.id}/details');
          if (!await launchUrl(url, mode: LaunchMode.externalApplication) && mounted) {
            showSnack(context, l.errorUnknown);
          }
      }
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget thumbnail(String version) => Hero(
    tag: 'document-${widget.id}',
    child: DocumentThumbnail(docId: widget.id, version: version, width: 60, height: 80),
  );

  Widget header(Document doc, Lookup lookup) {
    final info = [
      lookup.correspondents[doc.correspondent]?.name,
      lookup.documentTypes[doc.documentType]?.name,
      formatDate(context, doc.created),
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Row(
        children: [
          thumbnail(doc.modified?.toIso8601String() ?? ''),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: !doc.userCanChange || ref.read(_detail(doc.id)).value?.fromCache == true
                  ? null
                  : () async {
                      final updated = await showQuickEdit(context, doc);
                      if (updated == null || !mounted) return;
                      ref.invalidate(_detail(doc.id));
                      invalidateDocuments(ref);
                    },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(doc.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.titleMedium),
                  if (info.isNotEmpty)
                    Text(info, style: context.text.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                  DocumentReminderChip(docId: doc.id),
                  if (doc.tags.isNotEmpty)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: 4,
                        children: [
                          for (final id in doc.tags)
                            TagChip(
                              name: lookup.tags[id]?.name ?? '#$id',
                              color: lookup.tags[id]?.color,
                              textColor: lookup.tags[id]?.textColor,
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lookup = ref.watch(lookupProvider).value ?? const Lookup();
    final provider = _detail(widget.id);
    final value = ref.watch(provider);
    final doc = value.value?.data;
    final settings = ref.watch(appSettingsProvider);
    final kept = ref.watch(offlineIdsProvider).value?.contains(widget.id);
    // With automatic downloads every document is kept anyway; offline, a new copy cannot be fetched.
    final offlineAction = kept == null || (settings.offlineEnabled && settings.offlineAutoDownload)
        ? null
        : kept
        ? _Action.removeOffline
        : value.value?.fromCache == true
        ? null
        : _Action.keepOffline;
    final actions = {
      if (offlineAction == _Action.keepOffline) _Action.keepOffline: l.docsKeepOffline,
      if (offlineAction == _Action.removeOffline) _Action.removeOffline: l.docsRemoveOffline,
      _Action.remind: l.remindersRemindMe,
      if (doc?.hasArchive == true) _Action.save: '${l.actionDownload} · ${l.docsArchive}',
      _Action.saveOriginal: '${l.actionDownload} · ${l.docsOriginal}',
      if (doc?.hasArchive == true) _Action.share: '${l.actionShare} · ${l.docsArchive}',
      _Action.shareOriginal: '${l.actionShare} · ${l.docsOriginal}',
      if (ref.watch(clientProvider).supportsShareLinks) _Action.shareLinks: l.shareLinksTitle,
      _Action.pay: l.paymentMenu,
      // ---- pages feature
      if (doc != null &&
          canEditPages(
            doc,
            apiVersion: ref.watch(clientProvider).apiVersion,
            serverVersion: ref.watch(activeAccountProvider).serverVersion,
          ))
        _Action.editPages: l.pagesMenu,
      if (doc?.userCanChange == true) _Action.reprocess: l.pagesReprocess,
      // ----
      _Action.browser: l.docsOpenBrowser,
      if (doc?.userCanChange == true) _Action.delete: l.actionDelete,
    };
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: back),
        title: Text(l.navDocuments),
        actions: [
          if (doc != null) ...[
            if (doc.userCanChange)
              IconButton(
                tooltip: l.actionEdit,
                icon: const Icon(Icons.edit_outlined),
                onPressed: busy ? null : () => perform(_Action.edit, doc),
              ),
            PopupMenuButton<_Action>(
              enabled: !busy,
              onSelected: (v) => perform(v, doc),
              itemBuilder: (_) => [
                for (final e in actions.entries)
                  PopupMenuItem(
                    value: e.key,
                    child: Row(
                      spacing: 12,
                      children: [
                        if (e.key == _Action.remind) const Icon(Icons.notifications_active, size: 20),
                        if (e.key == _Action.keepOffline) const Icon(Icons.offline_pin_outlined, size: 20),
                        if (e.key == _Action.removeOffline) const Icon(Icons.cloud_off_outlined, size: 20),
                        if (e.key == _Action.shareLinks) const Icon(Icons.link, size: 20),
                        if (e.key == _Action.pay) const Icon(Icons.qr_code_2, size: 20),
                        if (e.key == _Action.editPages) const Icon(Icons.auto_stories, size: 20),
                        if (e.key == _Action.reprocess) const Icon(Icons.document_scanner_outlined, size: 20),
                        Flexible(
                          child: Text(
                            e.value,
                            style: e.key == _Action.delete ? TextStyle(color: context.colors.error) : null,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: AsyncView(
          value: value,
          loading: Stack(
            children: [
              if (widget.thumbnailVersion case final version?)
                Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: thumbnail(version)),
              const Center(child: CircularProgressIndicator()),
            ],
          ),
          onRetry: () => ref.invalidate(provider),
          data: (result) {
            final d = result.data;
            return DefaultTabController(
              length: 4,
              child: LayoutBuilder(
                builder: (ctx, box) => Column(
                  children: [
                    if (result.fromCache) OfflineBanner(updatedAt: result.updatedAt),
                    if (busy) const LinearProgressIndicator(),
                    if (box.maxHeight > 360 && MediaQuery.viewInsetsOf(ctx).bottom == 0) header(d, lookup),
                    TabBar(
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: [
                        for (final name in [l.docsPreview, l.docsDetails, l.docsContent, l.docsNotes]) Tab(text: name),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        // A zoomed preview needs horizontal drags for panning; the tabs stay reachable by tap.
                        physics: previewZoomed ? const NeverScrollableScrollPhysics() : null,
                        children: [
                          DocumentPreview(
                            key: ValueKey((d.id, d.modified)),
                            doc: d,
                            openOriginal: () => perform(_Action.shareOriginal, d),
                            onZoomedChanged: (value) {
                              if (mounted) setState(() => previewZoomed = value);
                            },
                          ),
                          DocumentDetails(doc: d, lookup: lookup),
                          DocumentContent(doc: d),
                          DocumentNotes(doc: d, changed: () => ref.invalidate(provider)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
