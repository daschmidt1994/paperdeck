import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/document_thumbnail.dart';
import 'document_files.dart';

class DocumentPreview extends ConsumerStatefulWidget {
  const DocumentPreview({super.key, required this.doc, required this.openOriginal});
  final Document doc;
  final VoidCallback openOriginal;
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
    progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final doc = widget.doc;
    return FutureBuilder<Object>(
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
          return _Pdf(path: file.path);
        } else {
          content = InteractiveViewer(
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
    );
  }
}

class _Pdf extends StatefulWidget {
  const _Pdf({required this.path});
  final String path;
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
  void dispose() {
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
                if (mounted) ready.value = true;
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
