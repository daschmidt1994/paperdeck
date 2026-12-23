import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import 'page_edit_model.dart';
import 'page_save_sheet.dart';
import 'pdf_page_source.dart';

/// Popped by the editor once the server has accepted the request.
class PageEditResult {
  const PageEditResult({required this.taskId, required this.options});
  final String? taskId;
  final PageSaveOptions options;
}

/// Rotate, delete, reorder and split the pages of a PDF document.
class PageEditorScreen extends ConsumerStatefulWidget {
  const PageEditorScreen({super.key, required this.document});
  final Document document;
  @override
  ConsumerState<PageEditorScreen> createState() => _PageEditorScreenState();
}

class _PageEditorScreenState extends ConsumerState<PageEditorScreen> {
  late final client = ref.read(clientProvider);
  final cancel = CancelToken();
  final scroll = ScrollController();
  final gridKey = GlobalKey();
  Timer? autoScroll;
  double scrollSpeed = 0;
  PdfPageSource? source;
  Object? error;
  PageEdit edit = PageEdit.initial(0);
  bool saving = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => error = null);
    try {
      final loaded = await ref.read(pdfPageSourceProvider)(client, widget.document, cancel);
      if (!mounted) {
        await loaded.dispose();
        return;
      }
      setState(() {
        source = loaded;
        edit = PageEdit.initial(loaded.pageCount);
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  void dispose() {
    cancel.cancel();
    autoScroll?.cancel();
    scroll.dispose();
    source?.dispose();
    super.dispose();
  }

  /// Scrolls the grid while a dragged page is held near its upper or lower edge.
  void dragTo(Offset global) {
    final box = gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final y = box.globalToLocal(global).dy;
    const edge = 80.0;
    scrollSpeed = y < edge
        ? -12
        : y > box.size.height - edge
        ? 12
        : 0;
    autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (scrollSpeed == 0 || !scroll.hasClients) return;
      scroll.jumpTo((scroll.offset + scrollSpeed).clamp(0, scroll.position.maxScrollExtent));
    });
  }

  void dragEnd() {
    autoScroll?.cancel();
    autoScroll = null;
    scrollSpeed = 0;
  }

  Future<void> save() async {
    final l = context.l10n;
    final options = await showModalBottomSheet<PageSaveOptions>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PageSaveSheet(edit: edit, createsVersion: client.apiVersion >= 10),
    );
    if (options == null || !mounted) return;
    final confirmed = await confirmDialog(
      context,
      title: l.pagesConfirmTitle,
      message: [
        summarizeEdit(context, edit),
        if (options.updateDocument) l.pagesReplace else l.pagesSaveNew,
        if (options.deleteOriginal) l.pagesDeleteOriginal,
      ].join('\n'),
      confirmLabel: l.actionSave,
      destructive: options.deleteOriginal,
    );
    if (!confirmed || !mounted || ref.read(clientProvider) != client) return;
    setState(() => saving = true);
    try {
      final taskId = await client.editPdf(
        widget.document.id,
        edit.operations,
        updateDocument: options.updateDocument,
        deleteOriginal: options.deleteOriginal,
        includeMetadata: options.includeMetadata,
      );
      if (mounted) Navigator.pop(context, PageEditResult(taskId: taskId, options: options));
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        showErrorSnack(context, e);
      }
    }
  }

  void enlarge(PageItem item) {
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: Text(ctx.l10n.pagesPageNumber(item.page))),
          body: SafeArea(
            child: InteractiveViewer(
              maxScale: 6,
              child: Center(
                child: RotatedBox(quarterTurns: item.rotate ~/ 90, child: source!.page(ctx, item.page)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PopScope(
      canPop: !edit.hasChanges && !saving,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || saving) return;
        final discard = await confirmDialog(context, title: l.pagesDiscardTitle, confirmLabel: l.pagesDiscard);
        if (discard && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.pagesTitle),
          actions: [TextButton(onPressed: edit.canSave && !saving ? save : null, child: Text(l.actionSave))],
        ),
        body: SafeArea(child: body(context)),
      ),
    );
  }

  Widget body(BuildContext context) {
    final l = context.l10n;
    if (error != null) return ErrorView(error: error!, onRetry: load);
    if (source == null) return const Center(child: CircularProgressIndicator());
    if (edit.items.isEmpty) return EmptyState(icon: Icons.auto_stories_outlined, title: l.pagesEmpty);
    // Output document of every position, to label the parts of a split.
    final operations = {for (final o in edit.operations) o.page: o.doc};
    return Column(
      children: [
        if (saving) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            edit.operations.isEmpty
                ? l.pagesAllDeleted
                : edit.hasChanges
                ? summarizeEdit(context, edit)
                : l.pagesHint,
            style: context.text.bodySmall,
          ),
        ),
        Expanded(
          child: AbsorbPointer(
            absorbing: saving,
            child: LayoutBuilder(
              builder: (ctx, box) {
                final columns = box.maxWidth >= 600 ? 3 : 2;
                final width = (box.maxWidth - 16 - (columns - 1) * 8) / columns;
                return GridView.builder(
                  key: gridKey,
                  controller: scroll,
                  padding: const EdgeInsets.all(8),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    mainAxisExtent: width * 1.2 + 64,
                  ),
                  itemCount: edit.items.length,
                  itemBuilder: (ctx, index) => tile(ctx, index, Size(width, width * 1.2 + 64), operations),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget tile(BuildContext context, int index, Size size, Map<int, int> parts) {
    final l = context.l10n;
    final item = edit.items[index];
    final part = parts[item.page];
    final card = Card(
      key: ValueKey('page-${item.page}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        // A split marker is drawn on the edge facing the next page.
        side: item.splitAfter && index < edit.items.length - 1
            ? BorderSide(color: context.colors.primary, width: 3)
            : BorderSide.none,
      ),
      child: Column(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => enlarge(item),
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: item.deleted ? 0.25 : 1,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Center(
                    child: RotatedBox(quarterTurns: item.rotate ~/ 90, child: source!.page(context, item.page)),
                  ),
                ),
              ),
            ),
          ),
          Text(
            [
              l.pagesPageNumber(item.page),
              if (item.deleted) l.pagesDeleted else if (edit.documentCount > 1) l.pagesPart(part! + 1),
            ].join(' · '),
            style: context.text.labelMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              button(l.pagesRotateLeft, Icons.rotate_left, item.deleted ? null : () => edit.rotate(index, -90)),
              button(l.pagesRotateRight, Icons.rotate_right, item.deleted ? null : () => edit.rotate(index, 90)),
              button(
                item.deleted ? l.actionUndo : l.actionDelete,
                item.deleted ? Icons.undo : Icons.delete_outline,
                () => edit.toggleDeleted(index),
              ),
              button(
                item.splitAfter ? l.pagesRemoveSplit : l.pagesSplitHere,
                Icons.content_cut,
                index == edit.items.length - 1 ? null : () => edit.toggleSplit(index),
                selected: item.splitAfter,
              ),
            ],
          ),
        ],
      ),
    );
    return DragTarget<int>(
      onWillAcceptWithDetails: (d) => d.data != index,
      onAcceptWithDetails: (d) => setState(() => edit = edit.move(d.data, index)),
      builder: (ctx, candidates, _) => LongPressDraggable<int>(
        data: index,
        onDragUpdate: (d) => dragTo(d.globalPosition),
        onDragEnd: (_) => dragEnd(),
        onDraggableCanceled: (_, _) => dragEnd(),
        feedback: SizedBox.fromSize(
          size: size * 0.8,
          child: Material(
            elevation: 8,
            borderRadius: BorderRadius.circular(12),
            child: Center(
              child: RotatedBox(quarterTurns: item.rotate ~/ 90, child: source!.page(ctx, item.page)),
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.3, child: card),
        child: AnimatedScale(
          duration: const Duration(milliseconds: 150),
          scale: candidates.isEmpty ? 1 : 0.92,
          child: card,
        ),
      ),
    );
  }

  Widget button(String tooltip, IconData icon, PageEdit Function()? change, {bool selected = false}) => IconButton(
    tooltip: tooltip,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 36, minHeight: 40),
    isSelected: selected,
    color: selected ? context.colors.primary : null,
    icon: Icon(icon, size: 20),
    onPressed: change == null ? null : () => setState(() => edit = change()),
  );
}
