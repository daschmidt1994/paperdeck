import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'scan_assembly.dart';
import 'scan_enhance.dart';

/// Long edge of the on-screen previews. Large enough for pinch zoom in the page viewer, small enough to be fast.
const scanPreviewEdge = 1400;

/// A page downscaled once so that switching modes does not decode the full photo again.
class ScanPreviewBase {
  const ScanPreviewBase(this.jpeg, this.exportPixels);
  final Uint8List jpeg;

  /// Pixel count of the page as it would be exported (limited to [scanMaxEdge]); used for the size estimate.
  final int exportPixels;
}

/// Enhanced preview of a page, without rotation (the UI rotates).
class ScanPreview {
  const ScanPreview(this.jpeg, this.estimatedBytes);
  final Uint8List jpeg;

  /// Estimated size of the exported page: the encoded preview scaled by the pixel count.
  final int estimatedBytes;
}

Future<ScanPreviewBase> loadScanPreviewBase(String path) => Isolate.run(() {
  final decoded = decodeScanFile(path);
  final long = max(decoded.width, decoded.height);
  final scale = min(1.0, scanMaxEdge / long);
  final exportPixels = (decoded.width * scale * decoded.height * scale).round();
  final small = limitLongEdge(decoded, scanPreviewEdge);
  return ScanPreviewBase(encodeScanJpeg(small, quality: 92), exportPixels);
});

Future<ScanPreview> renderScanPreview(ScanPreviewBase base, ScanMode mode, bool trim) => Isolate.run(() {
  var image = img.decodeJpg(base.jpeg);
  if (image == null) throw const FormatException();
  if (trim) image = trimBorder(image);
  image = enhance(image, mode);
  final jpeg = encodeScanJpeg(image);
  final scale = base.exportPixels / max(1, image.width * image.height);
  return ScanPreview(jpeg, (jpeg.length * scale).round());
});
