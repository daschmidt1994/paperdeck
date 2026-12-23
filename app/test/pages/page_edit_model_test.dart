import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/pdf_operations.dart';
import 'package:paperdeck/features/pages/page_edit_model.dart';

PdfPageOperation op(int page, [int rotate = 0, int doc = 0]) => PdfPageOperation(page: page, rotate: rotate, doc: doc);

void main() {
  test('untouched document cannot be saved', () {
    final edit = PageEdit.initial(3);
    expect(edit.operations, [op(1), op(2), op(3)]);
    expect(edit.hasChanges, isFalse);
    expect(edit.canSave, isFalse);
  });

  test('rotation is normalised in both directions', () {
    expect(PageEdit.initial(1).rotate(0, -90).items.single.rotate, 270);
    expect(PageEdit.initial(1).rotate(0, 90).rotate(0, 90).rotate(0, 90).rotate(0, 90).items.single.rotate, 0);
    expect(normalizeRotation(-450), 270);
    expect(PageEdit.initial(1).rotate(0, 90).rotate(0, -90).canSave, isFalse);
  });

  test('reorder, rotate, delete and split combine', () {
    final edit = PageEdit.initial(4).move(3, 0).rotate(0, 90).toggleDeleted(2).toggleSplit(1);
    // Order: 4, 1, (2 deleted), 3 with a split after page 1.
    expect(edit.operations, [op(4, 90), op(1), op(3, 0, 1)]);
    expect(edit.documentCount, 2);
    expect(edit.rotatedCount, 1);
    expect(edit.deletedCount, 1);
    expect(edit.reordered, isTrue);
    expect(edit.canSave, isTrue);
  });

  test('a split alone is a change', () {
    final edit = PageEdit.initial(2).toggleSplit(0);
    expect(edit.operations, [op(1), op(2, 0, 1)]);
    expect(edit.canSave, isTrue);
    expect(edit.toggleSplit(0).canSave, isFalse);
  });

  test('markers never produce empty documents', () {
    expect(PageEdit.initial(2).toggleSplit(1).canSave, isFalse, reason: 'marker after the last page');
    final edit = PageEdit.initial(4).toggleSplit(0).toggleSplit(1).toggleDeleted(1);
    expect(edit.operations, [op(1), op(3, 0, 1), op(4, 0, 1)]);
    final leading = PageEdit.initial(3).toggleSplit(0).toggleDeleted(0);
    expect(leading.operations, [op(2), op(3)]);
  });

  test('deleting all pages disables saving; undo restores', () {
    final edit = PageEdit.initial(2).toggleDeleted(0).toggleDeleted(1);
    expect(edit.operations, isEmpty);
    expect(edit.documentCount, 0);
    expect(edit.canSave, isFalse);
    expect(edit.toggleDeleted(0).canSave, isTrue);
  });

  test('moving a page back is no change', () {
    expect(PageEdit.initial(3).move(0, 2).canSave, isTrue);
    expect(PageEdit.initial(3).move(0, 2).move(2, 0).canSave, isFalse);
  });
}
