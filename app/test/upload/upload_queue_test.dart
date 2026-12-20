import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/upload/upload_queue.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late CacheDb db;
  late UploadQueue queue;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp();
    db = await CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfi);
    queue = UploadQueue(db, 'a', () async => dir);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('queue persists bytes and typed metadata in order, even with duplicate file names', () async {
    const metadata = UploadMetadata(
      tags: [5],
      archiveSerialNumber: 7,
      customFields: {
        3: false,
        8: [4, 9],
      },
    );
    for (final id in ['z', 'y']) {
      await queue.save(id, '../x.pdf', Uint8List.fromList(id.codeUnits), metadata);
    }
    final items = await queue.list();
    expect(items.map((e) => e.id), ['z', 'y']);
    expect(UploadMetadata.fromJson(items.first.metadata).toJson(), metadata.toJson());
    expect(await queue.source(items.first).read(), 'z'.codeUnits);
    await queue.remove(items.first);
    expect((await queue.list()).single.id, 'y');
    expect(queue.source(items.first).read(), throwsA(isA<FileSystemException>()));
  });

  test('account boundaries protect failed rows and explicit retry clears errors', () async {
    await queue.save('id', 'file', Uint8List(1), const UploadMetadata());
    final item = (await queue.list()).single;
    await queue.pause(item.id);
    expect((await queue.find(item.id))!.pending, isFalse);
    expect(await db.queuedUpload('b', item.id), isNull);
    await queue.mark(item, 'server error');
    expect(await db.uploadQueue('b'), isEmpty);
    await db.setUploadError('b', 'id', null);
    await db.removeUploadQueue('b', 'id');
    expect((await queue.list()).single.error, 'server error');
    await queue.mark(item, null);
    expect((await queue.list()).single.pending, isTrue);
    await db.clearAccount('a', support: dir);
    expect(await CacheDb.uploadDirectory(dir, 'a').exists(), isFalse);
    expect(await queue.list(), isEmpty);
  });
}
