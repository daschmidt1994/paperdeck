import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mime/mime.dart';

import '../pick/picked_files.dart';
import '../upload/upload_queue.dart';
import 'picker_roots.dart';

/// Keeps copies of new scans for Android's file picker (see [recentScans]), so that a document can be scanned first and
/// attached in another app right afterwards, before Paperless has processed it. Never fails: the upload does not
/// depend on it. Android only, like the picker integration.
final keepScansProvider = Provider<Future<void> Function(List<UploadFile> scans, {String? title})>((ref) {
  final cache = ref.watch(pickCacheDirectoryProvider);
  final rootsChanged = ref.watch(pickerRootsChangedProvider);
  return (scans, {title}) async {
    if (defaultTargetPlatform != TargetPlatform.android || scans.isEmpty) return;
    try {
      final directory = await PickedDirectory.create(await cache(), scan: true);
      for (final scan in scans) {
        final Uint8List bytes = await scan.read();
        await directory.write(
          bytes,
          title: title ?? scan.title,
          mimeType: lookupMimeType(scan.name) ?? 'application/pdf',
        );
      }
      await rootsChanged();
    } catch (_) {
      // E.g. no space left.
    }
  };
});

/// Removes every kept scan, e.g. on logout.
Future<void> deleteKeptScans(Directory cache) async {
  for (final directory in await scanDirectories(cache)) {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Already gone.
    }
  }
}
