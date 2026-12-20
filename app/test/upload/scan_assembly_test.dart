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
      page(300, 100),
      page(64, 92),
    ], asPdf: true)).single;
    final pdf = latin1.decode(bytes);
    expect(pdf, startsWith('%PDF-'));
    expect(pdf, contains('%%EOF'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf), hasLength(2));
    expect(
      pdf,
      matches(
        RegExp(r'/MediaBox\s*\[0 0 432 144\][\s\S]*?/MediaBox\s*\[0 0 595\.2\d+ 841\.8\d+\]'),
      ),
    );
  });

  test('bakes camera orientation before manual rotation and strips EXIF', () async {
    final scan = img.Image(width: 64, height: 100);
    scan.exif.imageIfd.orientation = 6;
    scan.exif.imageIfd.make = 'Camera';
    final file = File('${dir.path}/camera.jpg')..writeAsBytesSync(img.encodeJpg(scan));
    final page = ScanPage(file.path);
    final images = await assembleScan([page, page.rotate()], asPdf: false);
    final upright = img.decodeJpg(images.first)!;
    final rotated = img.decodeJpg(images.last)!;
    expect((upright.width, upright.height), (100, 64));
    expect((rotated.width, rotated.height), (64, 100));
    expect(upright.exif.imageIfd.make, isNull);
    expect(rotated.exif.imageIfd.orientation, isNull);
  });

  test('individual JPEGs apply rotation and limit the long edge', () async {
    final images = await assembleScan([
      page(4000, 400).rotate(),
      page(10, 20),
    ], asPdf: false);
    expect(
      images.map((bytes) {
        final image = img.decodeJpg(bytes)!;
        return (image.width, image.height);
      }),
      [(351, 3508), (10, 20)],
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
