import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import 'scan_page_widgets.dart';
import 'scan_review_model.dart';

/// Full-screen viewer: swipe between pages, pinch to zoom, rotate / change mode / trim / delete.
class ScanPageViewer extends StatefulWidget {
  const ScanPageViewer({super.key, required this.model, required this.initialIndex});
  final ScanReviewModel model;
  final int initialIndex;

  @override
  State<ScanPageViewer> createState() => _ScanPageViewerState();
}

class _ScanPageViewerState extends State<ScanPageViewer> {
  late final _controller = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  bool _zoomed = false;

  ScanReviewModel get _model => widget.model;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _delete() {
    if (_model.pages.length == 1) {
      _model.remove(0);
      Navigator.pop(context);
      return;
    }
    _model.remove(_index);
    setState(() {
      _zoomed = false;
      _index = _index.clamp(0, _model.pages.length - 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: _model,
      builder: (context, _) {
        if (_model.pages.isEmpty) return const Scaffold();
        final index = _index.clamp(0, _model.pages.length - 1);
        final page = _model.pages[index];
        return Scaffold(
          appBar: AppBar(title: Text(l.scanPageOf(index + 1, _model.pages.length))),
          body: PageView.builder(
            controller: _controller,
            physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
            itemCount: _model.pages.length,
            onPageChanged: (value) => setState(() => _index = value),
            itemBuilder: (context, i) => _ZoomablePage(
              key: ObjectKey(_model.pages[i].path),
              onZoomChanged: (zoomed) {
                if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
              },
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: ScanPreviewImage(model: _model, page: _model.pages[i]),
              ),
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  IconButton(
                    tooltip: l.uploadRotate,
                    icon: const Icon(Icons.rotate_right),
                    onPressed: () => _model.rotate(index),
                  ),
                  IconButton(
                    tooltip: l.scanModePage,
                    icon: Icon(scanModeIcon(_model.modeOf(page))),
                    onPressed: () => pickPageMode(context, _model, index),
                  ),
                  IconButton(
                    tooltip: l.scanTrim,
                    isSelected: _model.trimOf(page),
                    icon: const Icon(Icons.crop_outlined),
                    selectedIcon: const Icon(Icons.crop),
                    onPressed: () => _model.setPageTrim(index, !_model.trimOf(page)),
                  ),
                  IconButton(
                    tooltip: l.actionDelete,
                    color: context.colors.error,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _delete,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ZoomablePage extends StatefulWidget {
  const _ZoomablePage({super.key, required this.child, required this.onZoomChanged});
  final Widget child;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<_ZoomablePage> {
  final _transform = TransformationController();

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InteractiveViewer(
    transformationController: _transform,
    maxScale: 6,
    onInteractionEnd: (_) => widget.onZoomChanged(_transform.value.getMaxScaleOnAxis() > 1.01),
    child: widget.child,
  );
}
