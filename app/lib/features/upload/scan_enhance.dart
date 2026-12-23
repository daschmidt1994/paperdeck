import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../core/storage/scan_mode.dart';

export '../../core/storage/scan_mode.dart';

/// Longest edge of an exported page: A4 at 300 dpi.
const scanMaxEdge = 3508;

/// Pixels to remove from each side of a page.
class BorderInsets {
  const BorderInsets(this.left, this.top, this.right, this.bottom);
  static const none = BorderInsets(0, 0, 0, 0);
  final int left, top, right, bottom;
  bool get isNone => left == 0 && top == 0 && right == 0 && bottom == 0;

  @override
  String toString() => 'BorderInsets($left, $top, $right, $bottom)';
}

// ---------------------------------------------------------------------------
// Raw buffer helpers. Everything below works on Uint8List/Float32List, never on
// per-pixel Image accessors, so a 300 dpi A4 page stays fast.
// ---------------------------------------------------------------------------

/// Tightly packed RGB bytes of [image].
Uint8List _rgbBytes(img.Image image) {
  var source = image;
  if (source.format != img.Format.uint8 || source.hasPalette) {
    source = source.convert(format: img.Format.uint8, numChannels: source.numChannels, noAnimation: true);
  }
  final w = source.width, h = source.height;
  final raw = source.getBytes();
  if (source.numChannels == 3 && raw.length == w * h * 3) return raw;
  final channels = source.numChannels;
  final out = Uint8List(w * h * 3);
  for (var i = 0, o = 0; i < w * h; i++) {
    switch (channels) {
      case 1:
        out[o++] = raw[i];
        out[o++] = raw[i];
        out[o++] = raw[i];
      case 2:
        out[o++] = raw[i * 2];
        out[o++] = raw[i * 2];
        out[o++] = raw[i * 2];
      default:
        out[o++] = raw[i * channels];
        out[o++] = raw[i * channels + 1];
        out[o++] = raw[i * channels + 2];
    }
  }
  return out;
}

img.Image _fromGray(Uint8List gray, int w, int h) =>
    img.Image.fromBytes(width: w, height: h, bytes: gray.buffer, numChannels: 1);

img.Image _fromRgb(Uint8List rgb, int w, int h) =>
    img.Image.fromBytes(width: w, height: h, bytes: rgb.buffer, numChannels: 3);

Uint8List _luma(Uint8List rgb, int pixels) {
  final out = Uint8List(pixels);
  for (var i = 0, p = 0; i < pixels; i++, p += 3) {
    out[i] = (rgb[p] * 77 + rgb[p + 1] * 150 + rgb[p + 2] * 29) >> 8;
  }
  return out;
}

/// Block-average downscale by an integer [factor]. Returns (width, height, data).
(int, int, Uint8List) _boxDown(Uint8List src, int w, int h, int channels, int factor) {
  if (factor <= 1) return (w, h, src);
  final cw = (w + factor - 1) ~/ factor, ch = (h + factor - 1) ~/ factor;
  final out = Uint8List(cw * ch * channels);
  final sums = Int32List(cw * channels);
  for (var cy = 0; cy < ch; cy++) {
    sums.fillRange(0, sums.length, 0);
    final y0 = cy * factor, y1 = min(h, y0 + factor);
    for (var y = y0; y < y1; y++) {
      var p = y * w * channels;
      for (var x = 0; x < w; x++) {
        final base = (x ~/ factor) * channels;
        for (var c = 0; c < channels; c++) {
          sums[base + c] += src[p++];
        }
      }
    }
    final rows = y1 - y0;
    for (var cx = 0; cx < cw; cx++) {
      final cols = min(w, (cx + 1) * factor) - cx * factor;
      final n = rows * cols;
      for (var c = 0; c < channels; c++) {
        out[(cy * cw + cx) * channels + c] = (sums[cx * channels + c] + n ~/ 2) ~/ n;
      }
    }
  }
  return (cw, ch, out);
}

Float32List _toFloat(Uint8List data) {
  final out = Float32List(data.length);
  for (var i = 0; i < data.length; i++) {
    out[i] = data[i].toDouble();
  }
  return out;
}

/// Separable max filter with a square window of radius [r].
Float32List _dilate(Float32List src, int w, int h, int r) {
  final tmp = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var m = 0.0;
      for (var k = max(0, x - r); k <= min(w - 1, x + r); k++) {
        m = max(m, src[y * w + k]);
      }
      tmp[y * w + x] = m;
    }
  }
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var m = 0.0;
      for (var k = max(0, y - r); k <= min(h - 1, y + r); k++) {
        m = max(m, tmp[k * w + x]);
      }
      out[y * w + x] = m;
    }
  }
  return out;
}

/// Separable box blur on a small float grid (edges clamped).
Float32List _blurGrid(Float32List src, int w, int h, int r) {
  final tmp = Float32List(w * h);
  final n = 2 * r + 1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var s = 0.0;
      for (var k = -r; k <= r; k++) {
        s += src[y * w + (x + k).clamp(0, w - 1)];
      }
      tmp[y * w + x] = s / n;
    }
  }
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var s = 0.0;
      for (var k = -r; k <= r; k++) {
        s += tmp[(y + k).clamp(0, h - 1) * w + x];
      }
      out[y * w + x] = s / n;
    }
  }
  return out;
}

/// Bilinear sampler that upscales a coarse grid (cells of [factor] px) to full resolution row by row.
class _GridSampler {
  _GridSampler(this.grid, this.gw, this.gh, this.factor, int width)
    : _x0 = Int32List(width),
      _fx = Float32List(width),
      row = Float32List(width) {
    for (var x = 0; x < width; x++) {
      final g = ((x + 0.5) / factor - 0.5).clamp(0.0, gw - 1.0);
      final i = g.floor();
      _x0[x] = min(i, max(0, gw - 2));
      _fx[x] = gw == 1 ? 0 : g - _x0[x];
    }
  }

  final Float32List grid;
  final int gw, gh, factor;
  final Int32List _x0;
  final Float32List _fx;

  /// Interpolated values of the most recent [fill] call.
  final Float32List row;

  void fill(int y) {
    final g = ((y + 0.5) / factor - 0.5).clamp(0.0, gh - 1.0);
    final y0 = min(g.floor(), max(0, gh - 2));
    final fy = gh == 1 ? 0.0 : g - y0;
    final a = y0 * gw, b = (min(gh - 1, y0 + 1)) * gw;
    for (var x = 0; x < row.length; x++) {
      final i = _x0[x], j = min(gw - 1, i + 1), f = _fx[x];
      final top = grid[a + i] + (grid[a + j] - grid[a + i]) * f;
      final bot = grid[b + i] + (grid[b + j] - grid[b + i]) * f;
      row[x] = top + (bot - top) * fy;
    }
  }
}

/// 3x3-ish box blur (radius [r]) of a full resolution plane with running sums.
Uint8List _boxBlur(Uint8List src, int w, int h, int r) {
  final tmp = Uint8List(w * h);
  final n = 2 * r + 1;
  for (var y = 0; y < h; y++) {
    final o = y * w;
    var sum = 0;
    for (var k = -r; k <= r; k++) {
      sum += src[o + k.clamp(0, w - 1)];
    }
    for (var x = 0; x < w; x++) {
      tmp[o + x] = (sum + n ~/ 2) ~/ n;
      sum += src[o + min(w - 1, x + r + 1)] - src[o + max(0, x - r)];
    }
  }
  final out = Uint8List(w * h);
  final col = Int32List(w);
  for (var k = -r; k <= r; k++) {
    final o = k.clamp(0, h - 1) * w;
    for (var x = 0; x < w; x++) {
      col[x] += tmp[o + x];
    }
  }
  for (var y = 0; y < h; y++) {
    final o = y * w;
    for (var x = 0; x < w; x++) {
      out[o + x] = (col[x] + n ~/ 2) ~/ n;
    }
    final add = min(h - 1, y + r + 1) * w, sub = max(0, y - r) * w;
    for (var x = 0; x < w; x++) {
      col[x] += tmp[add + x] - tmp[sub + x];
    }
  }
  return out;
}

/// White point relative to the median paper brightness after shadow removal. Paper fibres, JPEG and sensor noise
/// spread the paper over roughly ±5 %; everything within 10 % below the median becomes pure white, like dedicated
/// scanner apps do. Faint pencil or stamp ink (typically 50-75 % of the paper) stays visible.
const _paperWhite = 0.90;

int _percentile(Int32List hist, int total, double p) {
  final target = total * p;
  var acc = 0;
  for (var i = 0; i < 256; i++) {
    acc += hist[i];
    if (acc >= target) return i;
  }
  return 255;
}

/// Coarse cell size used for background estimation: ~120 cells along the long edge.
int _cellSize(int w, int h) => max(1, max(w, h) ~/ 120);

/// Estimated paper brightness (per pixel) from a grid of block averages: dilation removes strokes, blur smooths.
(Float32List, int, int, int) _backgroundGrid(Uint8List luma, int w, int h) {
  final f = _cellSize(w, h);
  final (gw, gh, small) = _boxDown(luma, w, h, 1, f);
  final grid = _toFloat(small);
  final dilated = _dilate(grid, gw, gh, 3);
  return (_blurGrid(dilated, gw, gh, 3), gw, gh, f);
}

// ---------------------------------------------------------------------------
// Border trimming
// ---------------------------------------------------------------------------

/// Finds the strips of desk/table/shadow that remain around the paper after an automatic crop.
///
/// Works on a ~500 px copy: the paper colour is the median of the central region, a cell is "not paper" when it is
/// clearly darker or differently coloured, and each side is walked inward while enough cells of a line are not paper.
BorderInsets detectBorder(img.Image image) {
  final w = image.width, h = image.height;
  if (min(w, h) < 48) return BorderInsets.none;
  final f = max(1, max(w, h) ~/ 500);
  final (cw, ch, cells) = _boxDown(_rgbBytes(image), w, h, 3, f);
  final n = cw * ch;
  final ys = Uint8List(n), sat = Uint8List(n);
  for (var i = 0; i < n; i++) {
    final r = cells[i * 3], g = cells[i * 3 + 1], b = cells[i * 3 + 2];
    ys[i] = (r * 77 + g * 150 + b * 29) >> 8;
    final hi = max(r, max(g, b)), lo = min(r, min(g, b));
    sat[i] = hi == 0 ? 0 : (hi - lo) * 255 ~/ hi;
  }

  // Paper reference from the central region.
  final x0 = cw ~/ 4, x1 = cw - cw ~/ 4, y0 = ch ~/ 4, y1 = ch - ch ~/ 4;
  final yHist = Int32List(256);
  var centre = 0;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      yHist[ys[y * cw + x]]++;
      centre++;
    }
  }
  if (centre == 0) return BorderInsets.none;
  final paperY = _percentile(yHist, centre, 0.5);
  final sHist = Int32List(256);
  var bright = 0;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      if (ys[y * cw + x] >= paperY) {
        sHist[sat[y * cw + x]]++;
        bright++;
      }
    }
  }
  final paperS = _percentile(sHist, max(1, bright), 0.5);
  if (paperY < 120) return BorderInsets.none;

  var paperLike = 0;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final i = y * cw + x;
      if ((ys[i] - paperY).abs() <= paperY * 0.15 && (sat[i] - paperS).abs() <= 40) paperLike++;
    }
  }
  if (paperLike < centre * 0.6) return BorderInsets.none;

  final notPaper = Uint8List(n);
  for (var i = 0; i < n; i++) {
    notPaper[i] = ys[i] < paperY * 0.72 || (sat[i] - paperS).abs() > 51 ? 1 : 0;
  }

  // Share of non-paper cells of one line, judged on the central 76 % of the line only so that the bands of the
  // neighbouring sides do not count.
  double share(int side, int depth) {
    final horizontal = side == 0 || side == 2; // top/bottom lines are rows
    final length = horizontal ? cw : ch;
    final from = (length * 0.12).floor(), to = (length * 0.88).ceil();
    var count = 0;
    for (var k = from; k < to; k++) {
      final i = switch (side) {
        0 => depth * cw + k,
        2 => (ch - 1 - depth) * cw + k,
        1 => k * cw + depth,
        _ => k * cw + (cw - 1 - depth),
      };
      count += notPaper[i];
    }
    return count / max(1, to - from);
  }

  int walk(int side) {
    final dimension = side == 0 || side == 2 ? ch : cw;
    final maxDepth = (dimension * 0.12).floor();
    if (maxDepth < 2) return 0;
    if (max(share(side, 0), share(side, 1)) < 0.35) return 0;
    var last = -1, clean = 0;
    for (var d = 0; d <= maxDepth; d++) {
      if (share(side, d) >= 0.04) {
        last = d;
        clean = 0;
      } else if (++clean >= 2) {
        break;
      }
    }
    if (clean < 2) return 0; // border never ends: the page itself is not paper-like at the edge
    return last + 2; // plus one cell of safety margin
  }

  final top = walk(0), left = walk(1), bottom = walk(2), right = walk(3);
  return BorderInsets(min(left * f, w ~/ 4), min(top * f, h ~/ 4), min(right * f, w ~/ 4), min(bottom * f, h ~/ 4));
}

img.Image _crop(img.Image image, BorderInsets b) {
  final w = image.width - b.left - b.right, h = image.height - b.top - b.bottom;
  final c = image.numChannels;
  final src = image.getBytes();
  final stride = image.width * c;
  final out = Uint8List(w * h * c);
  for (var y = 0; y < h; y++) {
    final from = (y + b.top) * stride + b.left * c;
    out.setRange(y * w * c, (y + 1) * w * c, src, from);
  }
  return img.Image.fromBytes(width: w, height: h, bytes: out.buffer, numChannels: c);
}

/// Removes leftover background strips around the paper. Returns [image] itself when nothing is to be trimmed.
img.Image trimBorder(img.Image image) {
  final insets = detectBorder(image);
  return insets.isNone ? image : _crop(image, insets);
}

// ---------------------------------------------------------------------------
// Enhancement
// ---------------------------------------------------------------------------

/// Applies [mode]. The result is 1 channel for [ScanMode.document]/[ScanMode.blackWhite], 3 channels otherwise.
img.Image enhance(img.Image image, ScanMode mode) {
  if (mode == ScanMode.original) return image;
  final w = image.width, h = image.height;
  final rgb = _rgbBytes(image);
  return switch (mode) {
    ScanMode.document => _fromGray(_sharpen(_documentGray(rgb, w, h), w, h, 0.7), w, h),
    ScanMode.blackWhite => _fromGray(_threshold(_documentGray(rgb, w, h), w, h), w, h),
    ScanMode.color => _fromRgb(_colorEnhance(rgb, w, h), w, h),
    ScanMode.original => image,
  };
}

/// Grayscale with shadows divided out and levels set so paper is white and ink is black.
Uint8List _documentGray(Uint8List rgb, int w, int h) {
  final gray = _luma(rgb, w * h);
  final (grid, gw, gh, f) = _backgroundGrid(gray, w, h);
  final sampler = _GridSampler(grid, gw, gh, f, w);
  final hist = Int32List(256);
  for (var y = 0; y < h; y++) {
    sampler.fill(y);
    final row = sampler.row, o = y * w;
    for (var x = 0; x < w; x++) {
      final v = (gray[o + x] * 255 / max(row[x], 24)).round();
      final c = v > 255 ? 255 : v;
      gray[o + x] = c;
      hist[c]++;
    }
  }
  final white = max(32.0, _percentile(hist, w * h, 0.5) * _paperWhite);
  final black = min(_percentile(hist, w * h, 0.003).toDouble(), white * 0.35);
  final lut = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    final t = ((i - black) / (white - black)).clamp(0.0, 1.0);
    lut[i] = (pow(t, 1.25) * 255).round();
  }
  for (var i = 0; i < gray.length; i++) {
    gray[i] = lut[gray[i]];
  }
  return gray;
}

/// Unsharp mask on a plane (3x3 box blur as the low-pass).
Uint8List _sharpen(Uint8List plane, int w, int h, double amount) {
  final blurred = _boxBlur(plane, w, h, 1);
  final k = (amount * 256).round();
  for (var i = 0; i < plane.length; i++) {
    final v = plane[i] + (((plane[i] - blurred[i]) * k) >> 8);
    plane[i] = v < 0 ? 0 : (v > 255 ? 255 : v);
  }
  return plane;
}

/// Adaptive (Bradley style) threshold on the normalised plane with a soft edge of about 2 px.
Uint8List _threshold(Uint8List gray, int w, int h) {
  final f = max(1, max(w, h) ~/ 100);
  final (gw, gh, small) = _boxDown(gray, w, h, 1, f);
  final means = _blurGrid(_toFloat(small), gw, gh, 2);
  for (var i = 0; i < means.length; i++) {
    means[i] = (means[i] * 0.85).clamp(110.0, 200.0);
  }
  final sampler = _GridSampler(means, gw, gh, f, w);
  // A soft ramp of ±16 grey levels spreads over ~1-2 px for anti-aliased text edges.
  for (var y = 0; y < h; y++) {
    sampler.fill(y);
    final row = sampler.row, o = y * w;
    for (var x = 0; x < w; x++) {
      final v = ((gray[o + x] - (row[x] - 16)) * 8).round();
      gray[o + x] = v < 0 ? 0 : (v > 255 ? 255 : v);
    }
  }
  return gray;
}

Uint8List _colorEnhance(Uint8List input, int w, int h) {
  final n = w * h;
  final rgb = Uint8List.fromList(input); // never modify the caller's image
  final luma = _luma(rgb, n);
  final (bg, gw, gh, f) = _backgroundGrid(luma, w, h);

  // White balance: colour of the paper relative to its brightness, from the paper-like cells only.
  final (_, _, cells) = _boxDown(rgb, w, h, 3, f);
  final ratios = [<double>[], <double>[], <double>[]];
  for (var i = 0; i < gw * gh; i++) {
    final r = cells[i * 3], g = cells[i * 3 + 1], b = cells[i * 3 + 2];
    final y = (r * 77 + g * 150 + b * 29) / 256;
    if (y < 24 || y < bg[i] * 0.9) continue;
    ratios[0].add(r / y);
    ratios[1].add(g / y);
    ratios[2].add(b / y);
  }
  final balance = [
    for (final r in ratios)
      if (r.isEmpty) 1.0 else (r..sort())[r.length ~/ 2],
  ];

  final sampler = _GridSampler(bg, gw, gh, f, w);
  final hist = Int32List(256);
  for (var y = 0; y < h; y++) {
    sampler.fill(y);
    final row = sampler.row, o = y * w;
    for (var x = 0; x < w; x++) {
      final base = max(row[x], 24.0), p = (o + x) * 3;
      for (var c = 0; c < 3; c++) {
        final v = (rgb[p + c] * 255 / (base * max(balance[c], 0.2))).round();
        rgb[p + c] = v > 255 ? 255 : v;
      }
      hist[(rgb[p] * 77 + rgb[p + 1] * 150 + rgb[p + 2] * 29) >> 8]++;
    }
  }
  final white = max(32.0, _percentile(hist, n, 0.5) * _paperWhite);
  final black = min(_percentile(hist, n, 0.003).toDouble(), white * 0.25);
  final lut = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    lut[i] = (((i - black) / (white - black)).clamp(0.0, 1.0) * 255).round();
  }
  // Contrast, +15 % saturation and luma-only sharpening.
  final stretched = Uint8List(n);
  for (var i = 0, p = 0; i < n; i++, p += 3) {
    rgb[p] = lut[rgb[p]];
    rgb[p + 1] = lut[rgb[p + 1]];
    rgb[p + 2] = lut[rgb[p + 2]];
    stretched[i] = (rgb[p] * 77 + rgb[p + 1] * 150 + rgb[p + 2] * 29) >> 8;
  }
  final blurred = _boxBlur(stretched, w, h, 1);
  for (var i = 0, p = 0; i < n; i++, p += 3) {
    final y = stretched[i];
    final delta = ((y - blurred[i]) * 150) >> 8;
    for (var c = 0; c < 3; c++) {
      final v = y + (((rgb[p + c] - y) * 295) >> 8) + delta;
      rgb[p + c] = v < 0 ? 0 : (v > 255 ? 255 : v);
    }
  }
  return rgb;
}

// ---------------------------------------------------------------------------
// Geometry and encoding
// ---------------------------------------------------------------------------

/// Rotates clockwise by [turns] quarter turns on raw bytes.
img.Image rotateQuarterTurns(img.Image image, int turns) {
  final t = turns % 4;
  if (t == 0) return image;
  final w = image.width, h = image.height, c = image.numChannels;
  final src = image.getBytes();
  final nw = t == 2 ? w : h, nh = t == 2 ? h : w;
  final out = Uint8List(w * h * c);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final (nx, ny) = switch (t) {
        1 => (h - 1 - y, x),
        2 => (w - 1 - x, h - 1 - y),
        _ => (y, w - 1 - x),
      };
      final from = (y * w + x) * c, to = (ny * nw + nx) * c;
      for (var k = 0; k < c; k++) {
        out[to + k] = src[from + k];
      }
    }
  }
  return img.Image.fromBytes(width: nw, height: nh, bytes: out.buffer, numChannels: c);
}

/// Box-averaging downscale so the long edge is at most [maxEdge]. Never upscales.
img.Image limitLongEdge(img.Image image, int maxEdge) {
  final long = max(image.width, image.height);
  if (long <= maxEdge) return image;
  return img.copyResize(
    image,
    width: image.width >= image.height ? maxEdge : null,
    height: image.height > image.width ? maxEdge : null,
    interpolation: img.Interpolation.average,
  );
}

/// JPEG without EXIF. The encoder always writes three components; a grey image is expanded to R=G=B, which
/// compresses to the same size as a luminance-only file apart from a few header bytes.
Uint8List encodeScanJpeg(img.Image image, {int quality = 85}) {
  var out = image;
  if (image.numChannels == 1) {
    final gray = image.getBytes();
    final rgb = Uint8List(gray.length * 3);
    for (var i = 0, p = 0; i < gray.length; i++, p += 3) {
      rgb[p] = rgb[p + 1] = rgb[p + 2] = gray[i];
    }
    out = _fromRgb(rgb, image.width, image.height);
  } else if (image.numChannels != 3 || image.format != img.Format.uint8) {
    out = image.convert(format: img.Format.uint8, numChannels: 3);
  }
  out.exif = img.ExifData();
  return img.encodeJpg(out, quality: quality);
}
