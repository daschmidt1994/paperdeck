import 'package:flutter/foundation.dart';

import 'scan_assembly.dart';
import 'scan_enhance.dart';
import 'scan_preview.dart';

/// State shared by the review list and the full-screen page viewer.
class ScanReviewModel extends ChangeNotifier {
  ScanReviewModel({required List<ScanPage> pages, required this.mode, required this.trim}) : pages = [...pages];

  final List<ScanPage> pages;

  /// Image mode and border trimming for pages without their own override.
  ScanMode mode;
  bool trim;

  final _bases = <String, Future<ScanPreviewBase>>{};
  final _previews = <String, Future<ScanPreview>>{};
  final _sizes = <String, int>{};
  bool _disposed = false;

  ScanMode modeOf(ScanPage page) => page.mode ?? mode;
  bool trimOf(ScanPage page) => page.trim ?? trim;

  String _key(ScanPage page) => '${page.path}|${modeOf(page).name}|${trimOf(page)}';

  /// The enhanced preview of [page] for its current mode and trim setting. Cached per page, mode and trim.
  Future<ScanPreview> previewOf(ScanPage page) {
    final key = _key(page);
    return _previews.putIfAbsent(key, () async {
      final base = await _bases.putIfAbsent(page.path, () => loadScanPreviewBase(page.path));
      final preview = await renderScanPreview(base, modeOf(page), trimOf(page));
      if (!_disposed) {
        _sizes[key] = preview.estimatedBytes;
        notifyListeners();
      }
      return preview;
    });
  }

  /// Sum of the estimated page sizes, or null while a preview is still being computed.
  int? get estimatedBytes {
    var total = 0;
    for (final page in pages) {
      final size = _sizes[_key(page)];
      if (size == null) return null;
      total += size;
    }
    return total;
  }

  /// Sets the mode of the whole document; per-page overrides are dropped.
  void setMode(ScanMode value) {
    mode = value;
    for (var i = 0; i < pages.length; i++) {
      pages[i] = pages[i].withMode(null);
    }
    notifyListeners();
  }

  void setPageMode(int index, ScanMode? value) {
    pages[index] = pages[index].withMode(value);
    notifyListeners();
  }

  void setPageTrim(int index, bool value) {
    pages[index] = pages[index].withTrim(value);
    notifyListeners();
  }

  void rotate(int index) {
    pages[index] = pages[index].rotate();
    notifyListeners();
  }

  void remove(int index) {
    pages.removeAt(index);
    notifyListeners();
  }

  void move(int from, int to) {
    pages.insert(to, pages.removeAt(from));
    notifyListeners();
  }

  void addAll(List<ScanPage> added) {
    pages.addAll(added);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
