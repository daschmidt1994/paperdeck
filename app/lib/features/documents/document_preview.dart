import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/document_thumbnail.dart';
import 'document_files.dart';

/// Matrix changes can arrive during layout or while the tree is torn down, so the parent hears about them
/// after the frame instead of rebuilding in the middle of one.
void notifyZoomed(ValueChanged<bool>? callback, bool value) {
  if (callback == null) return;
  if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
    callback(value);
  } else {
    SchedulerBinding.instance.addPostFrameCallback((_) => callback(value));
  }
}

class DocumentPreview extends ConsumerStatefulWidget {
  const DocumentPreview({super.key, required this.doc, required this.openOriginal, this.onZoomedChanged});
  final Document doc;
  final VoidCallback openOriginal;

  /// Reports whether the preview is zoomed beyond the fitting size, so that a surrounding pager can stop
  /// claiming horizontal drags that the zoomed preview needs for panning.
  final ValueChanged<bool>? onZoomedChanged;
  @override
  ConsumerState<DocumentPreview> createState() => _DocumentPreviewState();
}

class _DocumentPreviewState extends ConsumerState<DocumentPreview> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final token = CancelToken();
  final progress = ValueNotifier<double?>(null);
  late final files = DocumentFiles(ref);
  late Future<Object> future = load();
  final transform = TransformationController();

  /// What the surrounding pager was last told.
  bool zoomed = false;

  /// Whether the content itself is zoomed beyond the fitting size.
  bool contentZoomed = false;

  /// Touch pointers currently down on the preview. A second finger starts a pinch, so the pager must let go of
  /// the gesture before its horizontal drag wins the arena and switches the tab instead of zooming.
  final pointers = <int>{};

  @override
  void initState() {
    super.initState();
    transform.addListener(() => setZoomed(transform.value.getMaxScaleOnAxis() > 1.01));
  }

  void setZoomed(bool value) {
    contentZoomed = value;
    report();
  }

  void report({bool now = false}) {
    final value = contentZoomed || pointers.length >= 2;
    if (value == zoomed) return;
    zoomed = value;
    if (now) {
      // Pointer events arrive outside of a frame; telling the pager right away lets it drop its drag
      // recognizer before the fingers have moved far enough for it to win.
      widget.onZoomedChanged?.call(value);
    } else {
      notifyZoomed(widget.onZoomedChanged, value);
    }
  }

  void pointerDown(PointerDownEvent e) {
    pointers.add(e.pointer);
    report(now: true);
  }

  void pointerGone(PointerEvent e) {
    if (pointers.remove(e.pointer)) report(now: true);
  }

  Future<Object> load() async {
    final doc = widget.doc;
    if (doc.isPdf) {
      return files.file(
        doc,
        forPreview: true,
        token: token,
        progress: (received, total) {
          if (mounted) progress.value = total > 0 ? received / total : null;
        },
      );
    }
    final local = await files.offline(doc.id);
    if (local != null) return local.readAsBytes();
    return files.client.preview(doc.id, cancelToken: token);
  }

  @override
  void dispose() {
    token.cancel();
    // Wait for any outstanding file operation before releasing its directory.
    unawaited(future.then((_) => files.release(), onError: (Object _) => files.release()));
    if (zoomed) notifyZoomed(widget.onZoomedChanged, false);
    pointers.clear();
    progress.dispose();
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final doc = widget.doc;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: pointerDown,
      onPointerUp: pointerGone,
      onPointerCancel: pointerGone,
      child: FutureBuilder<Object>(
        future: future,
        builder: (ctx, snapshot) {
          Widget content;
          if (snapshot.hasError) {
            content = SingleChildScrollView(
              child: ErrorView(
                error: snapshot.error!,
                onRetry: () => setState(() {
                  progress.value = null;
                  future = load();
                }),
              ),
            );
          } else if (snapshot.connectionState != ConnectionState.done) {
            content = Center(
              child: ValueListenableBuilder(
                valueListenable: progress,
                builder: (_, v, _) => CircularProgressIndicator(value: v),
              ),
            );
          } else if (snapshot.data case File file) {
            return _Pdf(path: file.path, onZoomedChanged: setZoomed);
          } else {
            content = InteractiveViewer(
              transformationController: transform,
              maxScale: 8,
              child: Image.memory(
                snapshot.data! as Uint8List,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => DocumentThumbnail(
                  docId: doc.id,
                  width: 240,
                  height: 320,
                  version: doc.modified?.toIso8601String() ?? '',
                ),
              ),
            );
          }
          if (doc.isPdf) return content;
          return Column(
            children: [
              Expanded(child: Center(child: content)),
              FilledButton.icon(
                onPressed: widget.openOriginal,
                icon: const Icon(Icons.ios_share),
                label: Text(ctx.l10n.docsOpenOriginal),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Pdf extends StatefulWidget {
  const _Pdf({required this.path, required this.onZoomedChanged});
  final String path;
  final ValueChanged<bool> onZoomedChanged;
  @override
  State<_Pdf> createState() => _PdfState();
}

class _PdfState extends State<_Pdf> {
  final viewer = PdfViewerController();
  late final searcher = PdfTextSearcher(viewer);
  final page = ValueNotifier<int>(1);
  final ready = ValueNotifier<bool>(false);
  bool searching = false;

  @override
  void initState() {
    super.initState();
    viewer.addListener(onMatrixChanged);
  }

  /// The document can be panned sideways once its laid-out width exceeds the view port.
  void onMatrixChanged() {
    if (!mounted || !ready.value) return;
    final wide = viewer.documentSize.width * viewer.currentZoom > viewer.viewSize.width + 1;
    widget.onZoomedChanged(wide);
  }

  @override
  void dispose() {
    viewer.removeListener(onMatrixChanged);
    searcher.dispose();
    page.dispose();
    ready.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      children: [
        Expanded(
          child: PdfViewer.file(
            widget.path,
            controller: viewer,
            params: PdfViewerParams(
              onViewerReady: (_, _) {
                if (!mounted) return;
                ready.value = true;
                onMatrixChanged();
              },
              onPageChanged: (n) {
                if (n != null && mounted) page.value = n;
              },
              pagePaintCallbacks: [searcher.pageTextMatchPaintCallback],
              errorBannerBuilder: (_, e, _, _) => SingleChildScrollView(child: ErrorView(error: e)),
            ),
          ),
        ),
        if (searching)
          ListenableBuilder(
            listenable: searcher,
            builder: (_, _) => Row(
              children: [
                Expanded(
                  child: TextField(
                    autofocus: true,
                    decoration: InputDecoration(hintText: l.actionSearch, isDense: true),
                    onChanged: (v) {
                      if (v.isEmpty) {
                        searcher.resetTextSearch();
                      } else {
                        searcher.startTextSearch(v);
                      }
                    },
                  ),
                ),
                if (searcher.isSearching)
                  const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Text('${(searcher.currentIndex ?? -1) + 1}/${searcher.matches.length}'),
                IconButton(
                  tooltip: l.docsPrevious,
                  icon: const Icon(Icons.expand_less),
                  onPressed: searcher.hasMatches ? searcher.goToPrevMatch : null,
                ),
                IconButton(
                  tooltip: l.docsNext,
                  icon: const Icon(Icons.expand_more),
                  onPressed: searcher.hasMatches ? searcher.goToNextMatch : null,
                ),
                IconButton(
                  tooltip: l.actionClose,
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    searcher.resetTextSearch();
                    setState(() => searching = false);
                  },
                ),
              ],
            ),
          )
        else
          ValueListenableBuilder(
            valueListenable: ready,
            builder: (_, loaded, _) => !loaded
                ? const SizedBox.shrink()
                : Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        tooltip: l.docsZoomOut,
                        onPressed: () => viewer.zoomDown(),
                        icon: const Icon(Icons.zoom_out),
                      ),
                      ValueListenableBuilder(
                        valueListenable: page,
                        builder: (_, number, _) => Text('$number / ${viewer.pageCount}'),
                      ),
                      IconButton(
                        tooltip: l.docsZoomIn,
                        onPressed: () => viewer.zoomUp(),
                        icon: const Icon(Icons.zoom_in),
                      ),
                      IconButton(
                        tooltip: l.actionSearch,
                        onPressed: () => setState(() => searching = true),
                        icon: const Icon(Icons.search),
                      ),
                    ],
                  ),
          ),
      ],
    );
  }
}
