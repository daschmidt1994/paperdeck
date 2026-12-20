import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'scan_enhance.dart';

class ScanPage {
  const ScanPage(this.path, {this.turns = 0, this.mode, this.trim});
  final String path;
  final int turns;

  /// Per-page override of the document's image mode (null = use the document default).
  final ScanMode? mode;

  /// Per-page override of the automatic border trimming (null = use the default).
  final bool? trim;

  ScanPage rotate() => ScanPage(path, turns: (turns + 1) % 4, mode: mode, trim: trim);
  ScanPage withMode(ScanMode? mode) => ScanPage(path, turns: turns, mode: mode, trim: trim);
  ScanPage withTrim(bool? trim) => ScanPage(path, turns: turns, mode: mode, trim: trim);
}

/// Decodes an image file and bakes in its camera orientation.
img.Image decodeScanFile(String path) {
  final decoded = img.decodeImage(File(path).readAsBytesSync());
  if (decoded == null) throw const FormatException();
  // bakeOrientation clones even upright images. Avoid a second full-resolution buffer.
  final orientation = decoded.exif.imageIfd.orientation;
  return orientation == null || orientation == 1 ? decoded : img.bakeOrientation(decoded);
}

/// Processes one page: limit size, trim, enhance, rotate and encode. Only the compressed result survives.
Uint8List renderScanPage(img.Image decoded, {required int turns, required ScanMode mode, required bool trim}) {
  // Downscaling first is equivalent for the result and much cheaper for the later passes.
  var image = limitLongEdge(decoded, scanMaxEdge);
  if (trim) image = trimBorder(image);
  image = enhance(image, mode);
  image = rotateQuarterTurns(image, turns);
  return encodeScanJpeg(image);
}

Uint8List _jpeg(ScanPage page, ScanMode mode, bool trim) =>
    renderScanPage(decodeScanFile(page.path), turns: page.turns, mode: page.mode ?? mode, trim: page.trim ?? trim);

/// Physical page size for an image of the given pixel size: A4 or Letter when the aspect ratio is close,
/// otherwise derived from 300 dpi with the short edge clamped to 2 in .. 8.27 in.
PdfPageFormat scanPageFormat(int width, int height) {
  final landscape = width > height;
  final shortPx = min(width, height).toDouble(), longPx = max(width, height).toDouble();
  final ratio = shortPx / longPx;
  double deviation(PdfPageFormat f) => (ratio / (f.width / f.height) - 1).abs();
  final candidates = [PdfPageFormat.a4, PdfPageFormat.letter].where((f) => deviation(f) <= 0.06).toList()
    ..sort((a, b) => deviation(a).compareTo(deviation(b)));
  double shortPt, longPt;
  if (candidates.isNotEmpty) {
    shortPt = candidates.first.width;
    longPt = candidates.first.height;
  } else {
    final scale = (shortPx * 72 / 300).clamp(2 * 72, 8.27 * 72) / shortPx;
    shortPt = shortPx * scale;
    longPt = longPx * scale;
  }
  return landscape ? PdfPageFormat(longPt, shortPt) : PdfPageFormat(shortPt, longPt);
}

Future<List<Uint8List>> assembleScan(
  List<ScanPage> pages, {
  required bool asPdf,
  ScanMode mode = ScanMode.document,
  bool trim = true,
}) => Isolate.run(() async {
  if (pages.isEmpty) throw ArgumentError.value(pages);
  if (!asPdf) return pages.map((page) => _jpeg(page, mode, trim)).toList();
  final document = pw.Document();
  for (final page in pages) {
    final image = pw.MemoryImage(_jpeg(page, mode, trim));
    final format = scanPageFormat(image.width!, image.height!);
    final scale = min(format.width / image.width!, format.height / image.height!);
    document.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Center(
          child: pw.SizedBox(
            width: image.width! * scale,
            height: image.height! * scale,
            child: pw.Image(image, fit: pw.BoxFit.fill),
          ),
        ),
      ),
    );
  }
  return [await document.save()];
});
