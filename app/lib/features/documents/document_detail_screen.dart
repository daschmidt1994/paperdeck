import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/accounts/session.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/api/models.dart';
import '../../../core/data/document_filter.dart';
import '../../../core/data/repository.dart';
import '../../../core/storage/app_settings.dart';
import '../../../core/storage/cache_db.dart';
import '../../../core/widgets/common.dart';
import 'custom_field_utils.dart';
import 'edit_document_screen.dart';

class DocumentDetailScreen extends ConsumerStatefulWidget {
  const DocumentDetailScreen({super.key, required this.documentId, this.accountId});

  final int documentId;
  final String? accountId;

  @override
  ConsumerState<DocumentDetailScreen> createState() => _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends ConsumerState<DocumentDetailScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  Document? _doc;
  bool _loading = true;
  ApiException? _error;
  List<Note> _notes = [];

  // PDF state
  Uint8List? _pdfBytes;
  bool _downloadingPdf = false;
  double? _downloadProgress;
  PdfViewerController? _pdfController;
  int _currentPdfPage = 0;
  int _pdfTotalPages = 0;

  // Text search in PDF
  PdfTextSearcher? _searcher;
  final TextEditingController _searchCtrl = TextEditingController();

  // Notes
  final TextEditingController _noteCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);

    // Ensure correct account if needed
    _ensureCorrectAccount();
    _loadDocument();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    _noteCtrl.dispose();
    _searcher?.dispose();
    super.dispose();
  }

  Future<void> _ensureCorrectAccount() async {
    if (widget.accountId == null) return;
    final session = ref.read(sessionProvider);
    if (session.hasValue && session.value?.active?.id != widget.accountId) {
      try {
        await ref.read(sessionProvider.notifier).switchTo(widget.accountId!);
      } on Exception {}
    }
  }

  Future<void> _loadDocument() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = ref.read(clientProvider);
      final doc = await client.document(widget.documentId);
      final notes = await client.notes(widget.documentId);
      setState(() {
        _doc = doc;
        _notes = notes;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
        showErrorSnack(context, e);
      }
    }
  }

  Future<void> _downloadPdf() async {
    setState(() {
      _downloadingPdf = true;
      _downloadProgress = null;
    });
    try {
      // Check offline cache first
      final account = ref.read(activeAccountProvider);
      final db = ref.read(cacheDbProvider);
      final offlineDoc = await db.offline(account.id, widget.documentId);
      if (offlineDoc != null && !kIsWeb) {
        final file = File(offlineDoc.path);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          setState(() {
            _pdfBytes = bytes;
            _downloadingPdf = false;
          });
          return;
        }
      }

      // Download archived version from server
      final tempDir = await Directory.systemTemp.createTemp('paperdeck_pdf_');
      final filePath = '${tempDir.path}/doc_${widget.documentId}.pdf';
      final savedName = await ref.read(clientProvider).downloadDocument(
        widget.documentId,
        filePath,
        onProgress: (received, total) {
          if (total > 0) setState(() => _downloadProgress = received / total);
        },
      );

      if (savedName != null || !kIsWeb) {
        final file = File(filePath);
        if (file.existsSync()) {
          final bytes = await file.readAsBytes();
          await db.putOffline(account.id, widget.documentId, filePath, bytes.length, null);
          setState(() {
            _pdfBytes = bytes;
            _downloadingPdf = false;
          });
        }
      }
    } on ApiException catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _downloadingPdf = false);
    }
  }

  Future<void> _deleteDocument() async {
    final confirmed = await confirmDialog(
      context,
      title: context.l10n.actionDelete,
      message: 'Move document to trash?',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await ref.read(clientProvider).deleteDocument(widget.documentId);
      invalidateMetadata(ref.invalidate);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> _downloadAndShare(bool original) async {
    try {
      final tempDir = await Directory.systemTemp.createTemp('paperdeck_dl_');
      final baseName = (_doc?.originalFileName ?? _doc?.archivedFileName ?? 'document')
          .replaceAll('/', '_');
      final ext = original ? '' : '.pdf';
      final filePath = '${tempDir.path}/${baseName}$ext';

      await ref.read(clientProvider).downloadDocument(
        widget.documentId,
        filePath,
        original: original,
      );

      final file = File(filePath);
      if (!file.existsSync()) return;

      await SharePlus.instance.share(ShareParams(files: [XFile(filePath)]));
    } on ApiException catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> _openInBrowser() async {
    if (_doc == null) return;
    final account = ref.read(activeAccountProvider);
    final url = '${account.baseUrl}/documents/${_doc!.id}/details';
    // url_launcher integration would go here
    debugPrint('Open in browser: $url');
  }

  void _startPdfSearch(String query) {
    if (_pdfController == null) return;
    _searcher?.dispose();
    _searcher = PdfTextSearcher(_pdfController!);
    _searcher!.addListener(() {
      if (mounted) setState(() {});
    });
    _searcher!.startTextSearch(query);
  }

  Widget _buildPreviewTab() {
    if (_doc?.mimeType != 'application/pdf' && _doc?.hasArchive != true) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.picture_as_pdf, size: 64, color: context.colors.onSurfaceVariant),
            const SizedBox(height: 16),
            FilledButton.tonal(onPressed: _downloadPdf, child: const Text('Download PDF')),
          ],
        ),
      );
    }

    if (_downloadingPdf) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CircularProgressIndicator(value: _downloadProgress),
          const SizedBox(height: 16),
          Text(
            _downloadProgress == null ? 'Downloading PDF...' : 'Preparing ${((_downloadProgress ?? 0) * 100).toStringAsFixed(0)}%',
          ),
        ],
      );
    }

    return Column(
      children: [
        // Search bar
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search text...',
                    prefixIcon: const Icon(Icons.search),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  onSubmitted: (val) {
                    if (_pdfController != null && val.isNotEmpty) _startPdfSearch(val);
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton(icon: const Icon(Icons.arrow_upward), onPressed: () => _searcher?.goToPrevMatch()),
              IconButton(icon: const Icon(Icons.arrow_downward), onPressed: () => _searcher?.goToNextMatch()),
            ],
          ),
        ),
        // PDF viewer
        if (_pdfBytes != null)
          Expanded(
            child: PdfViewer.data(
              _pdfBytes!,
              sourceName: 'doc_${widget.documentId}',
              params: PdfViewerParams(
                onDocumentLoadFinished: (ref2, succeeded) {
                  if (succeeded && mounted) {
                    final doc = ref2.resolveListenable();
                    setState(() => _pdfTotalPages = doc.document?.pages.length ?? 0);
                  }
                },
              ),
              initialPageNumber: 1,
            ),
          )
        else
          const Expanded(
            child: Center(child: Text('Tap thumbnail to download PDF for viewing')),
          ),
        // Page indicator
        Container(
          height: 36,
          color: context.colors.surfaceContainerHighest,
          alignment: Alignment.center,
          child: Text(_currentPdfPage > 0 && _pdfTotalPages > 0
              ? '$_currentPdfPage / $_pdfTotalPages'
              : ''),
        ),
      ],
    );
  }

  Widget _buildDetailsTab() {
    if (_doc == null) return const SizedBox.shrink();

    final lookupAsync = ref.watch(lookupProvider);

    return lookupAsync.when(
      data: (cachedLookup) {
        final lk = cachedLookup;
        final correspondent = _doc!.correspondent == null ? null : lk.correspondents[_doc!.correspondent];
        final type = _doc!.documentType == null ? null : lk.documentTypes[_doc!.documentType];
        final storagePath = _doc!.storagePath == null ? null : lk.storagePaths[_doc!.storagePath];

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow('Title', _doc!.title),
              _detailRowWithFilter('Correspondent', correspondent?.name ?? '—',
                  onTap: correspondent != null ? () => _filterBy(correspondent) : null),
              _detailRowWithFilter('Document Type', type?.name ?? '—',
                  onTap: type != null ? () => _filterBy(type) : null),
              _detailRowWithFilter('Storage Path', storagePath?.name ?? '—',
                  onTap: storagePath != null ? () => _filterBy(storagePath) : null),
              _detailRow('Date', formatDate(context, _doc!.created)),
              _detailRow('Added', formatDate(context, _doc!.added)),
              _detailRow('Modified', formatDate(context, _doc!.modified)),
              if (_doc!.archiveSerialNumber != null)
                _detailRow('ASN', _doc!.archiveSerialNumber.toString()),
              if (_doc!.pageCount != null)
                _detailRow('Pages', _doc!.pageCount.toString()),
              if (_doc!.mimeType != null)
                _detailRow('MIME Type', _doc!.mimeType!),
              if (_doc!.originalFileName != null)
                _detailRow('Original Filename', _doc!.originalFileName!),
              if (_doc!.tags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Tags', style: context.text.titleMedium),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: _doc!.tags.map((id) {
                    final tag = lk.tags[id];
                    return tag != null
                        ? TagChip(name: tag.name, color: tag.color, textColor: tag.textColor)
                        : Chip(label: Text('#$id'));
                  }).toList(),
                ),
              ],
              const Divider(height: 24),
              Text('Custom Fields', style: context.text.titleMedium),
              const SizedBox(height: 8),
              if (_doc!.customFields.isEmpty)
                Text('None', style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant))
              else
                for (final cf in _doc!.customFields) ...[
                  ListTile(
                    title: Text(lk.customFields[cf.field]?.name ?? 'Field #$cf.field'),
                    subtitle: Text(formatCustomFieldValue(
                      lk.customFields[cf.field] ?? CustomField(id: cf.field, name: '', dataType: CustomFieldType.string),
                      cf.value,
                    )),
                  ),
                ],
            ],
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => ErrorView(error: _, onRetry: _loadDocument),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 120, child: Text(label, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant))),
          const SizedBox(width: 8),
          Expanded(child: Text(value.isEmpty ? '—' : value, style: context.text.bodyLarge)),
        ],
      ),
    );
  }

  Widget _detailRowWithFilter(String label, String value, {VoidCallback? onTap}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 120, child: Text(label, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant))),
            const SizedBox(width: 8),
            Expanded(child: Text(value.isEmpty ? '—' : value, style: context.text.bodyLarge)),
            if (onTap != null) Icon(Icons.filter_alt_outlined, size: 18, color: context.colors.primary),
          ],
        ),
      ),
    );
  }

  void _filterBy(Label item) {
    ref.read(documentQueryProvider.notifier).update((q) {
      switch (item.kind) {
        case LabelKind.tag:
          return q.copyWith(tagIds: {...q.tagIds, item.id});
        case LabelKind.correspondent:
          return q.copyWith(correspondentIds: {...q.correspondentIds, item.id});
        case LabelKind.documentType:
          return q.copyWith(documentTypeIds: {...q.documentTypeIds, item.id});
        case LabelKind.storagePath:
          return q.copyWith(storagePathIds: {...q.storagePathIds, item.id});
      }
    });
    StatefulNavigationShell.maybeOf(context)?.goBranch(1);
  }

  Widget _buildContentTab() {
    if (_doc?.content == null) return const Center(child: Text('No OCR text available.'));
    return Padding(padding: const EdgeInsets.all(16), child: SelectableText(_doc!.content!));
  }

      children: [
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: _notes.length + 1,
            itemBuilder: (ctx, i) {
              if (i == _notes.length) return const SizedBox.shrink();
              final note = _notes[i];
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.note_outlined),
                  title: Text(note.note),
                  subtitle: Row(
                    children: [
                      if (note.created != null) Text(formatDate(context, note.created)),
                      const SizedBox(width: 8),
                      if (note.user != null) Text('by $note.user'),
                    ],
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      try {
                        final newNotes = await ref.read(clientProvider).deleteNote(widget.documentId, note.id);
                        setState(() => _notes = newNotes);
                        invalidateMetadata(ref.invalidate);
                      } on ApiException catch (e) {
                        if (mounted) showErrorSnack(context, e);
                      }
                    },
                  ),
                ),
              );
            },
            separatorBuilder: (_, __) => const SizedBox(height: 8),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: context.colors.surfaceContainerLowest,
            border: Border(top: BorderSide(color: context.colors.outline)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _noteCtrl,
                  decoration: InputDecoration(
                    hintText: context.l10n.docsAddNote,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  maxLines: null,
                  onSubmitted: (v) async {
                    if (v.trim().isEmpty) return;
                    try {
                      final newNotes = await ref.read(clientProvider).addNote(widget.documentId, v.trim());
                      setState(() {
                        _notes = newNotes;
                        _noteCtrl.clear();
                      });
                    } on ApiException catch (e) {
                      if (mounted) showErrorSnack(context, e);
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: () async {
                  if (_noteCtrl.text.trim().isEmpty) return;
                  try {
                    final newNotes = await ref.read(clientProvider).addNote(widget.documentId, _noteCtrl.text.trim());
                    setState(() {
                      _notes = newNotes;
                      _noteCtrl.clear();
                    });
                  } on ApiException catch (e) {
                    if (mounted) showErrorSnack(context, e);
                  }
                },
                child: Text(context.l10n.actionAdd),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null) return Scaffold(body: ErrorView(error: _error!));
    if (_doc == null) return Scaffold(body: EmptyState(icon: Icons.error_outline, title: 'Document not found'));

    return Scaffold(
      appBar: AppBar(
        title: Text(_doc!.title.isEmpty ? '(untitled)' : _doc!.title),
        actions: [
          IconButton(
            tooltip: context.l10n.actionEdit,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => EditDocumentScreen(documentId: widget.documentId)),
            ),
          ),
          IconButton(
            tooltip: context.l10n.docsOpenBrowser,
            icon: const Icon(Icons.open_in_browser),
            onPressed: _openInBrowser,
          ),
          PopupMenuButton<String>(
            tooltip: context.l10n.actionDownload,
            icon: const Icon(Icons.download_outlined),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'archived', child: Text('Archived version')),
              PopupMenuItem(value: 'original', child: Text('Original file')),
            ],
            onSelected: (v) => _downloadAndShare(v == 'original'),
          ),
          PopupMenuButton(
            icon: const Icon(Icons.delete_outline),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'trash',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline, size: 18, color: context.colors.error),
                    const SizedBox(width: 8),
                    Text(context.l10n.actionDelete, style: TextStyle(color: context.colors.error)),
                  ],
                ),
              ),
            ],
            onSelected: (_) => _deleteDocument(),
          ),
        ],
      ),
      body: Column(
        children: [
          // Thumbnail (Hero)
          GestureDetector(
            onTap: _downloadPdf,
            child: Hero(
              tag: 'document_thumbnail_${widget.documentId}',
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network(
                      '${ref.read(activeAccountProvider).baseUrl}/api/documents/${widget.documentId}/thumb/',
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                    if (_downloadingPdf)
                      Positioned.fill(
                        child: Container(
                          color: Colors.black54,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              CircularProgressIndicator(value: _downloadProgress),
                              const SizedBox(height: 8),
                              Text(_downloadProgress != null ? 'Preparing PDF...' : 'Loading PDF...'),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // Metadata row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (_doc!.correspondent != null) Chip(label: Text(_doc!.correspondent.toString())),
                if (_doc!.documentType != null) Chip(label: Text('Type #${_doc!.documentType}')),
                if (_doc!.storagePath != null) Chip(label: Text('Path #${_doc!.storagePath}')),
                if (_doc!.created != null) Chip(label: Text(formatDate(context, _doc!.created))),
              ],
            ),
          ),

          // Tabs
          TabBar(
            controller: _tabController,
            tabs: [
              Tab(text: context.l10n.docsPreview),
              Tab(text: context.l10n.docsDetails),
              Tab(text: context.l10n.docsContent),
            ],
          ),
          const Divider(height: 1),

          // Tab content
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [_buildPreviewTab(), _buildDetailsTab(), _buildContentTab()],
            ),
          ),

          // Notes section below tabs
          Container(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(_notes.isEmpty ? 'No notes yet' : 'Notes (${_notes.length})', style: context.text.titleSmall),
          ),
        ],
      ),
    );
  }
}
