import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paperdeck/features/upload/scan_assembly.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync());
  tearDown(() => dir.deleteSync(recursive: true));

  ScanPage page(int w, int h) {
    final file = File('${dir.path}/$w.png');
    file.writeAsBytesSync(img.encodePng(img.Image(width: w, height: h)));
    return ScanPage(file.path);
  }

  test('builds a PDF with a page per scan in review order', () async {
    final bytes = (await assembleScan([
      page(120, 80).rotate(),
      page(64, 92),
    ], asPdf: true)).single;
    final pdf = latin1.decode(bytes);
    expect(pdf, startsWith('%PDF-'));
    expect(pdf, contains('%%EOF'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf), hasLength(2));
    expect(
      pdf,
      matches(
        RegExp(r'/MediaBox\s*\[0 0 80 120\][\s\S]*?/MediaBox\s*\[0 0 64 92\]'),
      ),
    );
  });

  test('individual JPEGs apply rotation and limit the long edge', () async {
    final images = await assembleScan([
      page(2700, 270).rotate(),
      page(10, 20),
    ], asPdf: false);
    expect(
      images.map((bytes) {
        final image = img.decodeJpg(bytes)!;
        return (image.width, image.height);
      }),
      [(250, 2500), (10, 20)],
    );
  });

  test(
    'refuses an unreadable page instead of producing a partial PDF',
    () async {
      final bad = File('${dir.path}/bad')..writeAsStringSync('invalid');
      await expectLater(
        assembleScan([page(10, 10), ScanPage(bad.path)], asPdf: true),
        throwsFormatException,
      );
    },
  );
}
