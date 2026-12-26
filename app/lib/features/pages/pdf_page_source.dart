import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';

/// The pages of one PDF, as shown by the page editor.
abstract interface class PdfPageSource {
  int get pageCount;

  /// Renders the 1-based page [number] with its own orientation, fitted into the available space.
  Widget page(BuildContext context, int number);

  Future<void> dispose();
}

typedef PdfPageSourceLoader = Future<PdfPageSource> Function(
  PaperlessClient client,
  Document doc,
  CancelToken cancelToken,
);

/// Overridden in tests, which run without PDFium.
final pdfPageSourceProvider = Provider<PdfPageSourceLoader>((ref) => loadPdfrxPageSource);

/// Downloads the current original (the file the server edits; never a possibly stale offline copy).
Future<PdfPageSource> loadPdfrxPageSource(PaperlessClient client, Document doc, CancelToken cancelToken) async {
  final dir = await (await getApplicationCacheDirectory()).createTemp('paperdeck-pages-');
  try {
    final path = p.join(dir.path, 'document.pdf');
    await client.downloadDocument(doc.id, path, original: true, cancelToken: cancelToken);
    pdfrxFlutterInitialize();
    return _PdfrxPageSource(await PdfDocument.openFile(path), dir);
  } catch (_) {
    await dir.delete(recursive: true);
    rethrow;
  }
}

class _PdfrxPageSource implements PdfPageSource {
  _PdfrxPageSource(this.document, this.directory);
  final PdfDocument document;
  final Directory directory;

  @override
  int get pageCount => document.pages.length;

  @override
  Widget page(BuildContext context, int number) => PdfPageView(document: document, pageNumber: number);

  @override
  Future<void> dispose() async {
    await document.dispose();
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // The platform may already have evicted the cache entry.
    }
  }
}
