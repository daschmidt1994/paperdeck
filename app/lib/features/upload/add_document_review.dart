import 'dart:io';
import 'dart:typed_data';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import 'scan_assembly.dart';
import 'upload_queue.dart';

Future<List<ScanPage>> scanPages(BuildContext context) async {
  final l = context.l10n;
  try {
    final result = await CunningDocumentScanner.scanDocuments(
      scannerSource: ScannerSource.camera,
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
  const ScanReview({super.key, required this.pages, required this.asPdf});
  final List<ScanPage> pages;
  final bool asPdf;

  @override
  State<ScanReview> createState() => _ScanReviewState();
}

class _ScanReviewState extends State<ScanReview> {
  late final _pages = [...widget.pages];
  bool _busy = false;

  Future<void> _add() async {
    setState(() => _busy = true);
    final pages = await scanPages(context);
    if (mounted) {
      setState(() {
        _pages.addAll(pages);
        _busy = false;
      });
    }
  }

  UploadFile _file(String name, Uint8List bytes) => UploadFile(name, () async => bytes);

  Future<void> _finish() async {
    setState(() => _busy = true);
    try {
      final data = await assembleScan(_pages, asPdf: widget.asPdf);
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
            : _pages.isEmpty
            ? EmptyState(icon: Icons.document_scanner_outlined, title: l.uploadNoPages)
            : ReorderableListView.builder(
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.all(12),
                itemCount: _pages.length,
                onReorderItem: (from, to) => setState(() => _pages.insert(to, _pages.removeAt(from))),
                itemBuilder: (context, index) {
                  final page = _pages[index];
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
                          Expanded(
                            child: SizedBox(
                              height: 132,
                              child: RotatedBox(
                                quarterTurns: page.turns,
                                child: Image.file(
                                  File(page.path),
                                  cacheWidth: 400,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(child: Text(l.uploadPage(index + 1))),
                          Column(
                            children: [
                              IconButton(
                                tooltip: l.uploadRotate,
                                icon: const Icon(Icons.rotate_right),
                                onPressed: () => setState(() => _pages[index] = page.rotate()),
                              ),
                              IconButton(
                                tooltip: l.actionDelete,
                                color: context.colors.error,
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => setState(() => _pages.removeAt(index)),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              alignment: WrapAlignment.spaceAround,
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _busy ? null : _add,
                  icon: const Icon(Icons.add),
                  label: Text(l.uploadAddPages),
                ),
                FilledButton(onPressed: _busy || _pages.isEmpty ? null : _finish, child: Text(l.actionContinue)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
