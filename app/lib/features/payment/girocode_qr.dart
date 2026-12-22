import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:barcode/barcode.dart';
import 'package:material_ui/material_ui.dart';

/// Dark modules of a QR code (error correction level M) in unit coordinates (0..1).
List<Rect> qrModules(String data) {
  const side = 1000.0;
  final bars = Barcode.qrCode(errorCorrectLevel: BarcodeQRCorrectionLevel.medium)
      .make(data, width: side, height: side)
      .whereType<BarcodeBar>()
      .where((b) => b.black);
  return [for (final b in bars) Rect.fromLTWH(b.left / side, b.top / side, b.width / side, b.height / side)];
}

/// Black modules on white, with a quiet zone, whatever the app theme is (scanners need the contrast).
class QrPainter extends CustomPainter {
  const QrPainter(this.modules);
  final List<Rect> modules;

  static const quietZone = 0.1;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
    final inner = size.width * (1 - 2 * quietZone);
    final origin = size.width * quietZone;
    final paint = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (final r in modules) {
      canvas.drawRect(
        Rect.fromLTWH(origin + r.left * inner, origin + r.top * inner, r.width * inner, r.height * inner),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(QrPainter old) => old.modules != modules;
}

class GiroCodeQr extends StatelessWidget {
  const GiroCodeQr({super.key, required this.payload, this.size = 240, required this.semanticLabel});
  final String payload;
  final double size;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final modules = qrModules(payload);
    return Semantics(
      label: semanticLabel,
      image: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(size: Size.square(size), painter: QrPainter(modules)),
      ),
    );
  }
}

/// PNG of the QR code for sharing.
Future<Uint8List> renderQrPng(String payload, {double side = 1024}) async {
  final recorder = ui.PictureRecorder();
  QrPainter(qrModules(payload)).paint(Canvas(recorder), Size.square(side));
  final image = await recorder.endRecording().toImage(side.round(), side.round());
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}
