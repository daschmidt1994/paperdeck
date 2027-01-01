import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/documents_provider/kept_scans.dart';
import 'package:paperdeck/features/documents_provider/picker_roots.dart';
import 'package:paperdeck/features/pick/picked_files.dart';
import 'package:paperdeck/features/upload/upload_queue.dart';

void main() {
  late Directory dir;
  late ProviderContainer container;
  var notified = 0;

  final scan = UploadFile('Scan 2027-01-01.pdf', () async => Uint8List.fromList([1, 2]));

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    dir = await Directory.systemTemp.createTemp('kept_scans');
    notified = 0;
    container = ProviderContainer(
      overrides: [
        pickCacheDirectoryProvider.overrideWithValue(() async => dir),
        pickerRootsChangedProvider.overrideWithValue(() async => notified++),
      ],
    );
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    container.dispose();
    await dir.delete(recursive: true);
  });

  test('a scan from the app is kept under its title and announced to the file picker', () async {
    await container.read(keepScansProvider)([scan]);
    await container.read(keepScansProvider)([scan], title: 'Invoice');
    final scans = await recentScans(dir);
    expect(scans.map((s) => s.file.name), unorderedEquals(['Scan 2027-01-01.pdf', 'Invoice.pdf']));
    expect(File(scans.first.file.path).readAsBytesSync(), [1, 2]);
    expect(notified, 2);

    await deleteKeptScans(dir);
    expect(await recentScans(dir), isEmpty);
  });

  test('an unreadable scan does not disturb the upload', () async {
    await container.read(keepScansProvider)([UploadFile('x.pdf', () async => throw const FileSystemException())]);
    expect(await recentScans(dir), isEmpty);
  });

  test('nothing is kept on iOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await container.read(keepScansProvider)([scan]);
    expect(await recentScans(dir), isEmpty);
    expect(notified, 0);
  });
}
