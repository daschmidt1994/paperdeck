import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class ScanPage {
  const ScanPage(this.path, {this.turns = 0});
  final String path;
  final int turns;

  ScanPage rotate() => ScanPage(path, turns: (turns + 1) % 4);
}

/// Decode one page at a time. Only compressed images survive between pages.
Uint8List _jpeg(ScanPage page) {
  final decoded = img.decodeImage(File(page.path).readAsBytesSync());
  if (decoded == null) throw const FormatException();
  // bakeOrientation clones even upright images. Avoid a second full-resolution buffer.
  final orientation = decoded.exif.imageIfd.orientation;
  var image = orientation == null || orientation == 1 ? decoded : img.bakeOrientation(decoded);
  if (max(image.width, image.height) > 2500) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? 2500 : null,
      height: image.height > image.width ? 2500 : null,
      interpolation: img.Interpolation.average,
    );
  }
  if (page.turns != 0) image = img.copyRotate(image, angle: page.turns * 90);
  // Exclude capture metadata, including location.
  image.exif = img.ExifData();
  return img.encodeJpg(image, quality: 80);
}

Future<List<Uint8List>> assembleScan(
  List<ScanPage> pages, {
  required bool asPdf,
}) => Isolate.run(() async {
  if (pages.isEmpty) throw ArgumentError.value(pages);
  if (!asPdf) return pages.map(_jpeg).toList();
  final document = pw.Document();
  for (final page in pages) {
    final image = pw.MemoryImage(_jpeg(page));
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(
          image.width!.toDouble(),
          image.height!.toDouble(),
        ),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(image, fit: pw.BoxFit.fill),
      ),
    );
  }
  return [await document.save()];
});
