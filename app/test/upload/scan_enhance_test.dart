import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paperdeck/features/upload/scan_assembly.dart';
import 'package:paperdeck/features/upload/scan_enhance.dart';

/// A white page with text and rules, a shadow gradient, lying on a brown desk. The desk shows 3 % on the left,
/// 1.5 % on top, a skewed wedge of 0-2 % on the right and nothing at the bottom.
class _Scene {
  _Scene(int w, int h, {int seed = 7, bool dense = false}) : width = w, height = h {
    final rnd = Random(seed);
    final page = img.Image(width: w, height: h, numChannels: 3);
    img.fill(page, color: img.ColorRgb8(248, 248, 248));
    final k = w / 1240;
    final ink = img.ColorRgb8(30, 30, 30);
    final x0 = left + (0.025 * w).round();
    final lines = ['Invoice 2026-0042', 'Total 129.90 EUR', 'Thank you for your order', 'Paperdeck test page'];
    for (var i = 0; i < lines.length; i++) {
      img.drawString(
        page,
        lines[i],
        font: img.arial48,
        x: x0,
        y: top + (0.06 * h).round() + (i * 90 * k).round(),
        color: ink,
      );
    }
    if (dense) {
      // A page full of body text: paragraphs of small text lines.
      for (var line = 0; line < 55; line++) {
        if (line % 9 == 8) continue;
        img.drawString(
          page,
          'Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor ${line + 1}',
          font: img.arial24,
          x: x0,
          y: top + (0.26 * h).round() + line * (0.012 * h).round(),
          color: ink,
        );
      }
    }
    final bar = max(6, (0.005 * h).round());
    rules = [
      // near the top, left, right and bottom edge of the paper
      (x0, top + (0.02 * h).round(), (0.3 * w).round(), bar),
      (x0, top + (0.5 * h).round(), (0.4 * w).round(), bar),
      ((0.5 * w).round(), top + (0.45 * h).round(), (0.5 * w - 0.045 * w).round(), bar),
      (x0, h - (0.03 * h).round() - bar, (0.5 * w).round(), bar),
    ];
    for (final (x, y, rw, rh) in rules) {
      img.fillRect(page, x1: x, y1: y, x2: x + rw, y2: y + rh, color: ink);
    }
    blank = [
      (x0, (0.62 * h).round(), (0.2 * w).round(), (0.1 * h).round()),
      ((0.7 * w).round(), (0.62 * h).round(), (0.2 * w).round(), (0.1 * h).round()),
      ((0.4 * w).round(), (0.78 * h).round(), (0.2 * w).round(), (0.08 * h).round()),
    ];

    final src = page.getBytes(order: img.ChannelOrder.rgb);
    final out = Uint8List(w * h * 3);
    for (var y = 0; y < h; y++) {
      final rightEdge = w - (0.02 * w * y / h).round();
      for (var x = 0; x < w; x++) {
        final p = (y * w + x) * 3;
        final noise = rnd.nextInt(9) - 4;
        if (x < left || y < top || x >= rightEdge) {
          out[p] = (118 + noise + (x * 7 + y * 3) % 5).clamp(0, 255);
          out[p + 1] = (88 + noise).clamp(0, 255);
          out[p + 2] = (60 + noise).clamp(0, 255);
        } else {
          final shade = 1 - 0.22 * (x / w) - 0.05 * (y / h);
          for (var c = 0; c < 3; c++) {
            out[p + c] = (src[p + c] * shade + noise).round().clamp(0, 255);
          }
        }
      }
    }
    image = img.Image.fromBytes(width: w, height: h, bytes: out.buffer, numChannels: 3);
  }

  final int width, height;
  late final img.Image image;
  late final List<(int, int, int, int)> rules, blank;
  late final int left = (0.03 * width).round(), top = (0.015 * height).round();
}

Iterable<int> _grey(img.Image image, (int, int, int, int) box, int dx, int dy) sync* {
  final bytes = image.getBytes(order: img.ChannelOrder.rgb);
  final c = image.numChannels == 1 ? 1 : 3;
  final raw = image.numChannels == 1 ? image.getBytes() : bytes;
  final (x, y, w, h) = box;
  for (var j = y - dy; j < y - dy + h; j++) {
    for (var i = x - dx; i < x - dx + w; i++) {
      yield raw[(j * image.width + i) * c];
    }
  }
}

double _std(List<int> v) {
  final m = v.reduce((a, b) => a + b) / v.length;
  return sqrt(v.map((e) => (e - m) * (e - m)).reduce((a, b) => a + b) / v.length);
}

void main() {
  final scene = _Scene(1240, 1754);

  test('trimBorder removes the desk but keeps the text near the edges', () {
    final w = scene.width, h = scene.height;
    final b = detectBorder(scene.image);
    // Every side loses its desk (less than 0.5 % of the page is left) ...
    expect(b.left, greaterThanOrEqualTo(scene.left - 0.005 * w));
    expect(b.top, greaterThanOrEqualTo(scene.top - 0.005 * h));
    expect(b.right, greaterThanOrEqualTo(0.02 * w - 0.005 * w));
    expect(b.bottom, 0);
    // ... without cutting too much of the paper either (a few px of safety margin only).
    expect(b.left, lessThanOrEqualTo(scene.left + 0.012 * w));
    expect(b.top, lessThanOrEqualTo(scene.top + 0.012 * h));
    expect(b.right, lessThanOrEqualTo(0.02 * w + 0.012 * w));
    // The rules close to the edges are completely inside the result.
    for (final (x, y, rw, rh) in scene.rules) {
      expect(x, greaterThan(b.left));
      expect(y, greaterThan(b.top));
      expect(x + rw, lessThan(w - b.right));
      expect(y + rh, lessThanOrEqualTo(h - b.bottom));
    }
    final trimmed = trimBorder(scene.image);
    expect((trimmed.width, trimmed.height), (w - b.left - b.right, h - b.top - b.bottom));
  });

  test('a full-bleed dark photo is not trimmed', () {
    final photo = img.Image(width: 800, height: 1100, numChannels: 3);
    for (final p in photo) {
      p
        ..r = 25 + (p.x * 60 ~/ 800)
        ..g = 30 + (p.y * 50 ~/ 1100)
        ..b = 40;
    }
    expect(detectBorder(photo).isNone, isTrue);
    expect(trimBorder(photo), same(photo));
  });

  test('a clean page without border is not trimmed', () {
    final page = img.Image(width: 600, height: 800, numChannels: 3);
    img.fill(page, color: img.ColorRgb8(240, 240, 238));
    img.fillRect(page, x1: 60, y1: 80, x2: 500, y2: 100, color: img.ColorRgb8(20, 20, 20));
    expect(detectBorder(page).isNone, isTrue);
  });

  test('document mode whitens the paper, darkens the text and flattens the shadow', () {
    final b = detectBorder(scene.image);
    final out = enhance(trimBorder(scene.image), ScanMode.document);
    expect(out.numChannels, 1);
    final paper = [for (final box in scene.blank) ..._grey(out, box, b.left, b.top)];
    expect(paper.reduce(min), greaterThanOrEqualTo(245));
    expect(_std(paper), lessThan(3));
    for (final rule in scene.rules) {
      final (x, y, w, h) = rule;
      final ink = _grey(out, (x + w ~/ 4, y, w ~/ 2, h), b.left, b.top).toList();
      expect(ink.reduce(max), lessThanOrEqualTo(60));
    }
    // Left and right side of the page have the same paper brightness although the input differs by ~20 %.
    final left =
        _grey(out, scene.blank.first, b.left, b.top).reduce((a, c) => a + c) /
        scene.blank.first.$3 /
        scene.blank.first.$4;
    final right =
        _grey(out, scene.blank[1], b.left, b.top).reduce((a, c) => a + c) / scene.blank[1].$3 / scene.blank[1].$4;
    expect((left - right).abs(), lessThan(3));
  });

  test('a page full of text keeps white paper and readable ink', () {
    final dense = _Scene(1240, 1754, dense: true);
    final b = detectBorder(dense.image);
    final out = enhance(trimBorder(dense.image), ScanMode.document);
    final paper = _grey(out, (dense.left + 4, (0.3 * 1754).round(), 20, 400), b.left, b.top).toList(); // left margin
    expect(b.left, greaterThan(0));
    expect(paper.reduce(min), greaterThanOrEqualTo(235));
    final text = out.getBytes();
    final ink = text.where((v) => v < 90).length / text.length;
    expect(ink, inInclusiveRange(0.01, 0.2));
  });

  test('black and white mode yields almost only black and white', () {
    final out = enhance(trimBorder(scene.image), ScanMode.blackWhite);
    final bytes = out.getBytes();
    final extreme = bytes.where((v) => v <= 8 || v >= 247).length;
    expect(extreme / bytes.length, greaterThan(0.98));
    final black = bytes.where((v) => v <= 8).length;
    expect(black / bytes.length, inInclusiveRange(0.002, 0.2));
  });

  test('colour mode keeps colour, neutralises the paper and original is untouched', () {
    final tinted = img.Image(width: 400, height: 560, numChannels: 3);
    for (final p in tinted) {
      final shade = 1 - 0.2 * p.x / 400;
      p
        ..r = 235 * shade
        ..g = 225 * shade
        ..b = 190 * shade; // yellowish paper, shadow on the right
    }
    img.fillRect(tinted, x1: 100, y1: 100, x2: 300, y2: 112, color: img.ColorRgb8(180, 30, 30));
    final out = enhance(tinted, ScanMode.color);
    expect(out.numChannels, 3);
    final p = out.getPixel(50, 300);
    final q = out.getPixel(350, 300);
    for (final px in [p, q]) {
      expect(px.r, greaterThanOrEqualTo(245));
      expect(px.g, greaterThanOrEqualTo(245));
      expect(px.b, greaterThanOrEqualTo(245));
    }
    final ink = out.getPixel(200, 106);
    expect(ink.r, greaterThan(ink.g + 80));
    expect(identical(enhance(tinted, ScanMode.original), tinted), isTrue);
  });

  test('paper texture becomes clean white while faint marks and ink survive', () {
    // Real paper is not flat: fibres and sensor noise of about ±4 % plus a little shadow. Scanner apps clip that
    // to pure white; a faint pencil line (~65 % of the paper brightness) must stay visible.
    final rnd = Random(3);
    final page = img.Image(width: 600, height: 800, numChannels: 3);
    for (final p in page) {
      final shade = 1 - 0.1 * p.x / 600;
      final fibre = rnd.nextInt(19) - 9;
      final v = (232 * shade + fibre).round().clamp(0, 255);
      p
        ..r = v
        ..g = v
        ..b = (v - 6).clamp(0, 255);
    }
    img.fillRect(page, x1: 80, y1: 200, x2: 520, y2: 214, color: img.ColorRgb8(25, 25, 25)); // ink
    img.fillRect(page, x1: 80, y1: 400, x2: 520, y2: 404, color: img.ColorRgb8(150, 150, 150)); // pencil
    for (final mode in [ScanMode.color, ScanMode.document]) {
      final out = enhance(page, mode);
      final blank = [
        for (final box in [(60, 500, 480, 200), (60, 40, 480, 120)]) ..._grey(out, box, 0, 0),
      ];
      final white = blank.where((v) => v == 255).length / blank.length;
      expect(white, greaterThan(0.99), reason: '$mode: paper pixels at pure white');
      expect(_grey(out, (100, 401, 400, 2), 0, 0).reduce(max), lessThan(215), reason: '$mode: pencil line');
      expect(_grey(out, (100, 204, 400, 6), 0, 0).reduce(max), lessThan(70), reason: '$mode: ink');
    }
  });

  test('quarter turn rotation moves pixels clockwise', () {
    final a = img.Image(width: 3, height: 2, numChannels: 1)..setPixelRgb(0, 0, 200, 200, 200);
    final r = rotateQuarterTurns(a, 1);
    expect((r.width, r.height), (2, 3));
    expect(r.getBytes()[1], 200); // top-left of the source ends up top-right
    expect(rotateQuarterTurns(rotateQuarterTurns(a, 2), 2).getBytes(), a.getBytes());
  });

  test('PDF pages get their physical size', () {
    final a4 = scanPageFormat(2480, 3508);
    expect(a4.width, closeTo(595.28, 0.5));
    expect(a4.height, closeTo(841.89, 0.5));
    final a4Slightly = scanPageFormat(2300, 3400); // ~ 4 % off A4
    expect(a4Slightly.width, closeTo(595.28, 0.5));
    expect(a4Slightly.height, closeTo(841.89, 0.5));
    final landscape = scanPageFormat(3508, 2480);
    expect(landscape.width, closeTo(841.89, 0.5));
    expect(landscape.height, closeTo(595.28, 0.5));
    final letter = scanPageFormat(2550, 3300);
    expect(letter.width, closeTo(612, 0.5));
    expect(letter.height, closeTo(792, 0.5));
    final receipt = scanPageFormat(800, 2800); // 2.7 in wide strip at 300 dpi
    expect(receipt.width, closeTo(800 * 72 / 300, 0.5));
    expect(receipt.height, closeTo(2800 * 72 / 300, 0.5));
    final tiny = scanPageFormat(300, 900); // narrower than 2 in: clamped up, same aspect
    expect(tiny.width, closeTo(144, 0.5));
    expect(tiny.height, closeTo(432, 0.5));
    final huge = scanPageFormat(5000, 20000); // clamped to 8.27 in
    expect(huge.width, closeTo(8.27 * 72, 0.5));
  });

  test('performance on a 2480x3508 page', () {
    final big = _Scene(2480, 3508).image;
    final sw = Stopwatch()..start();
    final trimmed = trimBorder(big);
    final trimMs = sw.elapsedMilliseconds;
    final report = StringBuffer('trim ${trimMs}ms');
    for (final mode in [ScanMode.document, ScanMode.blackWhite, ScanMode.color]) {
      sw
        ..reset()
        ..start();
      final out = enhance(trimmed, mode);
      final enhanceMs = sw.elapsedMilliseconds;
      sw
        ..reset()
        ..start();
      final jpg = encodeScanJpeg(out);
      report.write(
        ' | ${mode.name}: enhance ${enhanceMs}ms, encode ${sw.elapsedMilliseconds}ms, ${jpg.length ~/ 1024} KiB',
      );
      expect(enhanceMs, lessThan(2000));
    }
    // ignore: avoid_print
    print('[scan perf] $report');
    expect(trimMs, lessThan(1000));
  });

  test('writes before/after samples', () {
    final dir = Platform.environment['PAPERDECK_SCAN_SAMPLES'];
    if (dir == null) return;
    Directory(dir).createSync(recursive: true);
    void save(String name, img.Image image) =>
        File('$dir/$name.jpg').writeAsBytesSync(encodeScanJpeg(image, quality: 90));
    save('0-input', scene.image);
    final dense = _Scene(1240, 1754, dense: true).image;
    save('4-dense-input', dense);
    save('4-dense-document', enhance(trimBorder(dense), ScanMode.document));
    save('4-dense-bw', enhance(trimBorder(dense), ScanMode.blackWhite));
    save('4-dense-color', enhance(trimBorder(dense), ScanMode.color));
    final trimmed = trimBorder(scene.image);
    save('1-trimmed-original', trimmed);
    for (final mode in [ScanMode.document, ScanMode.blackWhite, ScanMode.color]) {
      save('2-${mode.name}-untrimmed', enhance(scene.image, mode));
      save('3-${mode.name}', enhance(trimmed, mode));
    }
  }, skip: Platform.environment['PAPERDECK_SCAN_SAMPLES'] == null ? 'set PAPERDECK_SCAN_SAMPLES' : false);
}
