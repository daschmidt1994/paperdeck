import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import 'scan_assembly.dart';
import 'scan_enhance.dart';
import 'scan_review_model.dart';

String scanModeLabel(BuildContext context, ScanMode mode) {
  final l = context.l10n;
  return switch (mode) {
    ScanMode.document => l.scanModeDocument,
    ScanMode.blackWhite => l.scanModeBlackWhite,
    ScanMode.color => l.scanModeColor,
    ScanMode.original => l.scanModeOriginal,
  };
}

IconData scanModeIcon(ScanMode mode) => switch (mode) {
  ScanMode.document => Icons.auto_fix_high_outlined,
  ScanMode.blackWhite => Icons.contrast,
  ScanMode.color => Icons.palette_outlined,
  ScanMode.original => Icons.image_outlined,
};

/// Bottom sheet to pick the mode of one page, including "same as document".
Future<void> pickPageMode(BuildContext context, ScanReviewModel model, int index) {
  final l = context.l10n;
  final page = model.pages[index];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(l.scanModePage, style: sheet.text.titleMedium),
              ),
            ),
            for (final mode in [null, ...ScanMode.values])
              ListTile(
                leading: Icon(mode == null ? Icons.sync_alt : scanModeIcon(mode)),
                title: Text(mode == null ? l.scanModeDefault : scanModeLabel(sheet, mode)),
                trailing: page.mode == mode ? Icon(Icons.check, color: sheet.colors.primary) : null,
                onTap: () {
                  Navigator.pop(sheet);
                  model.setPageMode(index, mode);
                },
              ),
          ],
        ),
      ),
    ),
  );
}

/// The enhanced preview of one page with a shimmer while it is being computed.
class ScanPreviewImage extends StatelessWidget {
  const ScanPreviewImage({super.key, required this.model, required this.page, this.fit = BoxFit.contain});
  final ScanReviewModel model;
  final ScanPage page;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final preview = model.previewOf(page);
    return FutureBuilder(
      key: ValueKey(preview),
      future: preview,
      builder: (context, snapshot) {
        final Widget child;
        if (snapshot.hasError) {
          child = Center(
            key: const ValueKey('error'),
            child: Tooltip(message: context.l10n.scanPreviewFailed, child: const Icon(Icons.broken_image_outlined)),
          );
        } else if (snapshot.hasData) {
          child = RotatedBox(
            key: const ValueKey('image'),
            quarterTurns: page.turns,
            child: Image.memory(snapshot.requireData.jpeg, fit: fit, gaplessPlayback: true),
          );
        } else {
          child = const ScanShimmer(key: ValueKey('shimmer'));
        }
        return AnimatedSwitcher(duration: const Duration(milliseconds: 250), child: child);
      },
    );
  }
}

class ScanShimmer extends StatefulWidget {
  const ScanShimmer({super.key});

  @override
  State<ScanShimmer> createState() => _ScanShimmerState();
}

class _ScanShimmerState extends State<ScanShimmer> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = context.colors.surfaceContainerHighest;
    final highlight = context.colors.surfaceContainerLow;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          gradient: LinearGradient(
            begin: Alignment(-1.5 + 3 * _controller.value, -0.3),
            end: Alignment(-0.5 + 3 * _controller.value, 0.3),
            colors: [base, highlight, base],
          ),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}
