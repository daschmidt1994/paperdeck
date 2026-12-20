import 'dart:typed_data';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import '../../core/storage/scan_mode.dart';
import 'scan_assembly.dart';
import 'scan_page_viewer.dart';
import 'scan_page_widgets.dart';
import 'scan_review_model.dart';
import 'upload_queue.dart';

Future<List<ScanPage>> scanPages(BuildContext context) async {
  final l = context.l10n;
  try {
    final result = await CunningDocumentScanner.scanDocuments(
      scannerSource: ScannerSource.cameraAndGallery,
      androidScannerMode: AndroidScannerMode.full,
      output: ScanOutput.images,
    );
    if (result == null) return [];
    if (result.discardedPages > 0 && context.mounted) showSnack(context, l.uploadLimit);
    return result.images.map(ScanPage.new).toList();
  } on CunningDocumentScannerException catch (e) {
    if (context.mounted) {
      showSnack(context, e.code?.toLowerCase() == 'permission_denied' ? l.uploadScanDenied : l.uploadScanError);
    }
  } catch (_) {
    if (context.mounted) showSnack(context, l.uploadScanError);
  }
  return [];
}

class ScanReview extends StatefulWidget {
  const ScanReview({
    super.key,
    required this.pages,
    required this.asPdf,
    this.mode = ScanMode.document,
    this.trim = true,
  });
  final List<ScanPage> pages;
  final bool asPdf;

  /// Initial image mode of the whole document and whether borders are trimmed (from the settings).
  final ScanMode mode;
  final bool trim;

  @override
  State<ScanReview> createState() => _ScanReviewState();
}

class _ScanReviewState extends State<ScanReview> {
  late final _model = ScanReviewModel(pages: widget.pages, mode: widget.mode, trim: widget.trim);
  bool _busy = false;

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    setState(() => _busy = true);
    final pages = await scanPages(context);
    if (mounted) {
      _model.addAll(pages);
      setState(() => _busy = false);
    }
  }

  UploadFile _file(String name, Uint8List bytes) => UploadFile(name, () async => bytes);

  Future<void> _finish() async {
    setState(() => _busy = true);
    try {
      final data = await assembleScan(_model.pages, asPdf: widget.asPdf, mode: _model.mode, trim: _model.trim);
      if (!mounted) return;
      final name = '${context.l10n.uploadScanName} ${DateFormat('yyyy-MM-dd HH-mm-ss').format(DateTime.now())}';
      Navigator.pop(context, <UploadFile>[
        if (widget.asPdf)
          _file('$name.pdf', data.single)
        else
          for (final (index, bytes) in data.indexed) _file('$name-${index + 1}.jpg', bytes),
      ]);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        showSnack(context, context.l10n.uploadScanError);
      }
    }
  }

  void _open(int index) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => ScanPageViewer(model: _model, initialIndex: index),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(l.uploadReview)),
        body: _busy
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [const CircularProgressIndicator(), const SizedBox(height: 12), Text(l.uploadPrepare)],
                ),
              )
            : ListenableBuilder(
                listenable: _model,
                builder: (context, _) => _model.pages.isEmpty
                    ? EmptyState(icon: Icons.document_scanner_outlined, title: l.uploadNoPages)
                    : Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                            child: SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<ScanMode>(
                                showSelectedIcon: false,
                                segments: [
                                  for (final mode in ScanMode.values)
                                    ButtonSegment(
                                      value: mode,
                                      label: Text(
                                        scanModeLabel(context, mode),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                ],
                                selected: {_model.mode},
                                onSelectionChanged: (value) => _model.setMode(value.single),
                              ),
                            ),
                          ),
                          Expanded(child: _pageList(context)),
                        ],
                      ),
              ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: ListenableBuilder(
              listenable: _model,
              builder: (context, _) {
                final size = _model.estimatedBytes;
                return Row(
                  children: [
                    TextButton.icon(
                      onPressed: _busy ? null : _add,
                      icon: const Icon(Icons.add),
                      label: Text(l.uploadAddPages),
                    ),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: Text(
                          size == null || _model.pages.isEmpty ? '' : l.scanEstimate(formatBytes(size)),
                          key: ValueKey(size == null),
                          textAlign: TextAlign.center,
                          style: context.text.labelLarge?.copyWith(color: context.colors.onSurfaceVariant),
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: _busy || _model.pages.isEmpty ? null : _finish,
                      child: Text(l.actionContinue),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _pageList(BuildContext context) {
    final l = context.l10n;
    final pages = _model.pages;
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      itemCount: pages.length,
      onReorderItem: _model.move,
      itemBuilder: (context, index) {
        final page = pages[index];
        return Card(
          key: ValueKey(page.path),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: index,
                  child: Tooltip(
                    message: l.uploadReorder,
                    child: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.drag_handle)),
                  ),
                ),
                Tooltip(
                  message: l.scanViewPage,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _open(index),
                    child: SizedBox(
                      width: 104,
                      height: 148,
                      child: Hero(
                        tag: page.path,
                        child: ScanPreviewImage(model: _model, page: page),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.uploadPage(index + 1), style: context.text.titleSmall),
                      Wrap(
                        spacing: 6,
                        children: [
                          ActionChip(
                            avatar: Icon(scanModeIcon(_model.modeOf(page)), size: 18),
                            label: Text(scanModeLabel(context, _model.modeOf(page))),
                            onPressed: () => pickPageMode(context, _model, index),
                          ),
                          FilterChip(
                            label: Text(l.scanTrim),
                            selected: _model.trimOf(page),
                            onSelected: (value) => _model.setPageTrim(index, value),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          IconButton(
                            tooltip: l.uploadRotate,
                            icon: const Icon(Icons.rotate_right),
                            onPressed: () => _model.rotate(index),
                          ),
                          IconButton(
                            tooltip: l.actionDelete,
                            color: context.colors.error,
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _model.remove(index),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
