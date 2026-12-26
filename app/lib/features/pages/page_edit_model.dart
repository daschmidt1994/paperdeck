import '../../core/api/pdf_operations.dart';

/// One source page in the editor. The list order is the output order.
class PageItem {
  const PageItem(this.page, {this.rotate = 0, this.deleted = false, this.splitAfter = false});

  /// 1-based page number in the source file.
  final int page;

  /// Clockwise rotation in degrees, always 0, 90, 180 or 270.
  final int rotate;
  final bool deleted;

  /// A split marker: the following pages go into the next document.
  final bool splitAfter;

  PageItem copyWith({int? rotate, bool? deleted, bool? splitAfter}) => PageItem(
    page,
    rotate: rotate ?? this.rotate,
    deleted: deleted ?? this.deleted,
    splitAfter: splitAfter ?? this.splitAfter,
  );
}

int normalizeRotation(int degrees) => ((degrees ~/ 90) % 4) * 90;

/// Immutable editing state of the page editor.
class PageEdit {
  const PageEdit._(this.items);

  factory PageEdit.initial(int pageCount) =>
      PageEdit._(List.unmodifiable([for (var i = 1; i <= pageCount; i++) PageItem(i)]));

  final List<PageItem> items;

  PageEdit _replace(int index, PageItem item) => PageEdit._(List.unmodifiable([...items]..[index] = item));

  /// Rotates the page at [index] by [degrees] (a multiple of 90, negative turns left).
  PageEdit rotate(int index, int degrees) =>
      _replace(index, items[index].copyWith(rotate: normalizeRotation(items[index].rotate + degrees)));

  PageEdit toggleDeleted(int index) => _replace(index, items[index].copyWith(deleted: !items[index].deleted));

  PageEdit toggleSplit(int index) => _replace(index, items[index].copyWith(splitAfter: !items[index].splitAfter));

  /// Moves the page at [from] so that it ends up at position [to].
  PageEdit move(int from, int to) {
    final next = [...items];
    next.insert(to, next.removeAt(from));
    return PageEdit._(List.unmodifiable(next));
  }

  /// The pages of the result. Deleted pages are omitted; markers that would create an empty document are ignored.
  List<PdfPageOperation> get operations {
    final result = <PdfPageOperation>[];
    var doc = 0;
    var split = false;
    for (final item in items) {
      if (!item.deleted) {
        if (split && result.isNotEmpty) doc++;
        split = false;
        result.add(PdfPageOperation(page: item.page, rotate: item.rotate, doc: doc));
      }
      split = split || item.splitAfter;
    }
    return result;
  }

  /// Number of output documents.
  int get documentCount => operations.isEmpty ? 0 : operations.last.doc + 1;

  int get rotatedCount => items.where((i) => !i.deleted && i.rotate != 0).length;

  int get deletedCount => items.where((i) => i.deleted).length;

  /// Whether the remaining pages are in a different order than in the source.
  bool get reordered {
    var last = 0;
    for (final item in items.where((i) => !i.deleted)) {
      if (item.page < last) return true;
      last = item.page;
    }
    return false;
  }

  bool get hasChanges => rotatedCount > 0 || deletedCount > 0 || reordered || documentCount > 1;

  /// Saving needs a change and at least one remaining page.
  bool get canSave => operations.isNotEmpty && hasChanges;
}
