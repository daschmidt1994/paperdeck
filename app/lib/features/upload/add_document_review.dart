// Review screen for scanned pages: thumbnails, reorder by drag, delete, rotate, add more.
//
// After the scanner returns page images, this screen lets the user:
// - View thumbnails in order
// - Reorder pages by drag-and-drop
// - Delete pages
// - Rotate pages 90°
// - Add more pages by scanning again
// Then continue to the upload form.

import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/widgets/common.dart';

/// State of a scanned page in the review screen.
class ReviewPage {
  ReviewPage({
    required this.path,
    this.rotation = 0,
  });

  final String path;
  int rotation; // 0, 90, 180, 270

  ReviewPage copyWith({String? path, int? rotation}) => ReviewPage(
        path: path ?? this.path,
        rotation: rotation ?? this.rotation,
      );

  int get rotatedRotation => (rotation ~/ 90) % 4 * 90;
}

/// Shows the review screen for scanned pages. Returns the final list of paths
/// (in order) when the user taps "Continue".
Future<List<String>> showReviewScreen(
  BuildContext context, {
  required List<String> initialPaths,
  required Map<String, dynamic> metadata,
}) async {
  final pages = initialPaths
      .map((path) => ReviewPage(path: path))
      .toList();

  final result = await showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _ReviewScreen(pages: pages),
  );

  return result ?? const [];
}

class _ReviewScreen extends StatefulWidget {
  const _ReviewScreen({required this.pages});

  final List<ReviewPage> pages;

  @override
  State<_ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<_ReviewScreen> {
  late List<ReviewPage> _pages = List.from(widget.pages);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = context.colors;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Row(
              children: [
                Text(l.reviewTitle, style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                const Spacer(),
                TextButton(
                  onPressed: _addMorePages,
                  child: Text(l.reviewAddPages),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Thumbnails grid
            Flexible(
              child: _pages.isEmpty
                  ? Center(
                      child: Text(
                        'No pages',
                        style: context.text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    )
                  : GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 0.75,
                      ),
                      itemCount: _pages.length,
                      itemBuilder: (ctx, i) => _PageThumbnail(
                        page: _pages[i],
                        index: i,
                        onDelete: () => _deletePage(i),
                        onRotate: () => _rotatePage(i),
                        onTap: () => _showPageDetails(i),
                      ),
                    ),
            ),
            const SizedBox(height: 16),
            // Continue button
            FilledButton(
              onPressed: _pages.isEmpty ? null : _continue,
              child: Text(l.reviewContinue),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _deletePage(int index) {
    if (_pages.length <= 1) return;
    setState(() => _pages.removeAt(index));
  }

  void _rotatePage(int index) {
    setState(() {
      _pages[index] = _pages[index].copyWith(
        rotation: (_pages[index].rotation + 90) % 360,
      );
    });
  }

  Future<void> _addMorePages() async {
    try {
      final result = await CunningDocumentScanner.scanDocuments(
        noOfPages: 10,
        scannerSource: ScannerSource.camera,
        output: ScanOutput.images,
        androidScannerMode: AndroidScannerMode.full,
      );
      if (result != null && result.images.isNotEmpty) {
        final supportDir = await getApplicationSupportDirectory();
        final newPages = <ReviewPage>[];
        for (final path in result.images) {
          final dest = '${supportDir.path}/paperdeck/upload/${Uuid().v4()}.jpg';
          await File(path).copy(dest);
          newPages.add(ReviewPage(path: dest));
        }
        await CunningDocumentScanner.cleanCache();
        setState(() => _pages.addAll(newPages));
      }
    } on CunningDocumentScannerException catch (e) {
      if (e.code != 'permission_denied') {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('Scan failed: ${e.message}')));
      }
    }
  }

  Future<void> _showPageDetails(int index) async {
    final page = _pages[index];
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Page ${index + 1}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Rotation: ${page.rotation}°'),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 90),
                  child: const Text('Rotate 90°'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, -1),
                  child: Text('Delete'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (result == 90) {
      setState(() {
        _pages[index] = _pages[index].copyWith(
          rotation: (page.rotation + 90) % 360,
        );
      });
    } else if (result == -1 && _pages.length > 1) {
      setState(() => _pages.removeAt(index));
    }
  }

  void _continue() {
    Navigator.pop(context, _pages.map((p) => p.path).toList());
  }
}

class _PageThumbnail extends StatelessWidget {
  const _PageThumbnail({
    required this.page,
    required this.index,
    required this.onDelete,
    required this.onRotate,
    required this.onTap,
  });

  final ReviewPage page;
  final int index;
  final VoidCallback onDelete;
  final VoidCallback onRotate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return GestureDetector(
      onTap: onTap,
      child: Stack(
        children: [
          // Thumbnail
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              File(page.path),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (ctx, error, stackTrace) => Container(
                color: colors.surfaceVariant,
                child: const Icon(Icons.image_not_supported_outlined),
              ),
            ),
          ),
          // Index badge
          Positioned(
            top: 4,
            left: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.surfaceVariant.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '${index + 1}',
                style: context.text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
          ),
          // Action buttons
          Positioned(
            top: 4,
            right: 4,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.rotate_right, size: 16),
                  onPressed: onRotate,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 16),
                  onPressed: onDelete,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
