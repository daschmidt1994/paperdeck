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

  /// Removes picks older than a day (their callers have long read them), then creates a fresh directory.
  static Future<PickedDirectory> create(Directory cache, {DateTime? now}) async {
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
    final directory = Directory(p.join(root.path, const Uuid().v4()));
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

final pickCacheDirectoryProvider = Provider<Future<Directory> Function()>((ref) => getApplicationCacheDirectory);
