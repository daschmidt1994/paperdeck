/// One page of the PDF produced by `edit_pdf` (schema `PdfEditOperationRequest`).
class PdfPageOperation {
  const PdfPageOperation({required this.page, this.rotate = 0, this.doc = 0});

  /// 1-based page number in the source file.
  final int page;

  /// Clockwise rotation relative to the source page: 0, 90, 180 or 270.
  final int rotate;

  /// Index of the output document (greater than 0 only when splitting).
  final int doc;

  Map<String, int> toJson() => {'page': page, 'rotate': rotate, 'doc': doc};

  @override
  bool operator ==(Object other) =>
      other is PdfPageOperation && other.page == page && other.rotate == rotate && other.doc == doc;

  @override
  int get hashCode => Object.hash(page, rotate, doc);

  @override
  String toString() => 'PdfPageOperation(page: $page, rotate: $rotate, doc: $doc)';
}
