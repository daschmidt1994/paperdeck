import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'pick_bridge.dart';

/// File name for a document handed to another app, built from its title (the receiving app shows and uploads it
/// under this name).
String pickedFileName(String title, String extension) {
  final suffix = '.$extension';
  var base = title.replaceAll(RegExp(r'[\x00-\x1f\x7f\\/:*?"<>|]'), '_').trim();
  if (base.toLowerCase().endsWith(suffix.toLowerCase())) base = base.substring(0, base.length - suffix.length);
  base = base.replaceFirst(RegExp(r'^[.\s]+'), '');
  // File systems limit a name to 255 bytes, not characters.
  final short = StringBuffer();
  var bytes = 0;
  for (final rune in base.runes.take(100)) {
    final character = String.fromCharCode(rune);
    bytes += utf8.encode(character).length;
    if (bytes > 200) break;
    short.write(character);
  }
  base = short.toString().replaceFirst(RegExp(r'[.\s]+$'), '');
  return '${base.isEmpty ? 'document' : base}$suffix';
}

/// Extension matching [mimeType]; Android derives the type of the returned URI from it.
String pickedExtension(String mimeType, [String? fileName]) {
  if (mimeType == 'application/pdf') return 'pdf';
  final own = p.extension(fileName ?? '').replaceFirst('.', '').toLowerCase();
  if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(own) && lookupMimeType('file.$own') == mimeType) return own;
  if (mimeType == 'image/jpeg') return 'jpg';
  return extensionFromMime(mimeType) ?? 'bin';
}

/// One directory below `cache/picked/`, the only place the pick FileProvider exposes (res/xml/picked_paths.xml).
class PickedDirectory {
  PickedDirectory._(this.directory);
  final Directory directory;
  final _names = <String>{};

  /// Removes picks older than a day (their callers have long read them), then creates a fresh directory. [scan]
  /// marks it as holding a new scan, so [recentScans] can offer it again.
  static Future<PickedDirectory> create(Directory cache, {DateTime? now, bool scan = false}) async {
    final root = Directory(p.join(cache.path, 'picked'));
    await root.create(recursive: true);
    final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 1));
    await for (final entry in root.list(followLinks: false)) {
      try {
        if ((await entry.stat()).modified.isBefore(cutoff)) await entry.delete(recursive: true);
      } on FileSystemException {
        // Already gone.
      }
    }
    final directory = Directory(p.join(root.path, '${scan ? pickedScanPrefix : ''}${const Uuid().v4()}'));
    await directory.create();
    return PickedDirectory._(directory);
  }

  Future<PickedFile> copy(File source, {required String title, required String mimeType, String? fileName}) async {
    final target = _target(title, mimeType, fileName);
    await source.copy(target.path);
    return PickedFile(path: target.path, name: p.basename(target.path), mimeType: mimeType);
  }

  Future<PickedFile> write(Uint8List bytes, {required String title, required String mimeType}) async {
    final target = _target(title, mimeType, null);
    await target.writeAsBytes(bytes, flush: true);
    return PickedFile(path: target.path, name: p.basename(target.path), mimeType: mimeType);
  }

  File _target(String title, String mimeType, String? fileName) {
    final name = pickedFileName(title, pickedExtension(mimeType, fileName));
    var candidate = name;
    for (var counter = 2; !_names.add(candidate.toLowerCase()); counter++) {
      candidate = '${p.basenameWithoutExtension(name)} ($counter)${p.extension(name)}';
    }
    return File(p.join(directory.path, candidate));
  }
}

/// Directory name prefix of picks that hold a new scan.
const pickedScanPrefix = 'scan-';

/// How long a scan stays on offer in [recentScans]; [PickedDirectory.create] removes it a day after it was made.
const recentScanAge = Duration(hours: 12);

/// A scan that is still in `cache/picked/`.
class RecentScan {
  const RecentScan(this.file, this.modified, this.size);
  final PickedFile file;
  final DateTime modified;
  final int size;
}

/// The directories below `cache/picked/` that hold scans.
Future<List<Directory>> scanDirectories(Directory cache) async {
  final root = Directory(p.join(cache.path, 'picked'));
  if (!await root.exists()) return const [];
  return [
    await for (final entry in root.list(followLinks: false))
      if (entry is Directory && p.basename(entry.path).startsWith(pickedScanPrefix)) entry,
  ];
}

/// Scans of the last [recentScanAge], newest first, from the app and from the pick screen. They can be attached
/// before Paperless has finished processing them. The pick screen also offers them because the calling app can lose
/// its result when Android stops it in the background while the camera runs (Chrome then reloads the page and shows
/// "insufficient memory for the previous operation").
Future<List<RecentScan>> recentScans(Directory cache, {DateTime? now, int limit = 3}) async {
  final cutoff = (now ?? DateTime.now()).subtract(recentScanAge);
  final scans = <RecentScan>[];
  for (final directory in await scanDirectories(cache)) {
    try {
      await for (final file in directory.list(followLinks: false)) {
        if (file is! File) continue;
        final stat = await file.stat();
        if (stat.modified.isBefore(cutoff)) continue;
        final name = p.basename(file.path);
        final mimeType = lookupMimeType(name) ?? 'application/octet-stream';
        scans.add(RecentScan(PickedFile(path: file.path, name: name, mimeType: mimeType), stat.modified, stat.size));
      }
    } on FileSystemException {
      // Removed meanwhile.
    }
  }
  scans.sort((a, b) => b.modified.compareTo(a.modified));
  return scans.take(limit).toList();
}

final pickCacheDirectoryProvider = Provider<Future<Directory> Function()>((ref) => getApplicationCacheDirectory);
