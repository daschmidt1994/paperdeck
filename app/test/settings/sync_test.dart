import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/core/storage/offline_ids.dart';
import 'package:paperdeck/core/widgets/document_thumbnail.dart';
import 'package:paperdeck/features/sync/offline_storage.dart';
import 'package:paperdeck/features/sync/sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/fake_adapter.dart';

class _Session extends SessionNotifier {
  _Session(this.client);
  final PaperlessClient client;

  @override
  Future<Session> build() async {
    const account = ServerAccount(id: 'a', baseUrl: 'https://example.com', username: 'test');
    return Session(accounts: const [account], active: account, client: client);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory root;
  late FakeAdapter adapter;
  late CacheDb db;
  late ProviderContainer container;
  late SyncService sync;
  late bool wifi;
  late StreamController<bool> connection;
  late List<int> ids;
  late String modified;
  late int downloads;

  setUp(() async {
    wifi = true;
    connection = StreamController<bool>.broadcast(sync: true);
    ids = [1, 2];
    modified = '2026-01-01T10:00:00Z';
    downloads = 0;
    root = await Directory.systemTemp.createTemp('paperdeck-sync');
    db = await CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfi);
    adapter = FakeAdapter();
    for (final endpoint in [
      'tags',
      'correspondents',
      'document_types',
      'storage_paths',
      'custom_fields',
      'saved_views',
    ]) {
      adapter.on('GET', '/api/$endpoint/', (_) => FakeResponse(200, json: {'results': []}));
    }
    adapter.on('GET', '/api/statistics/', (_) => FakeResponse(200, json: {'documents_total': ids.length}));
    adapter.on('GET', '/api/documents/', (r) {
      final i = int.parse(r.query['page']) - 1;
      return FakeResponse(
        200,
        json: {
          'count': ids.length,
          if (i + 1 < ids.length) 'next': 'next',
          'results': [
            if (i < ids.length)
              {'id': ids[i], 'title': 'Résumé', 'modified': modified, 'original_file_name': 'doc.jpg'},
          ],
        },
      );
    });
    for (final id in ids) {
      adapter.on('GET', '/api/documents/$id/download/', (_) {
        downloads++;
        return FakeResponse(
          200,
          bytes: [id, downloads],
          headers: {
            if (id == 1) 'content-disposition': ['attachment; filename="archive.pdf"'],
          },
        );
      });
    }
    final client = PaperlessClient(baseUrl: '', token: '', dio: fakeDio(adapter));
    SharedPreferences.setMockInitialValues({'offlineEnabled': true, 'offlineAutoDownload': true});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => _Session(client)),
        cacheDbProvider.overrideWithValue(db),
        sharedPreferencesProvider.overrideWithValue(prefs),
        offlineRootProvider.overrideWithValue(() async => root),
        wifiChangesProvider.overrideWithValue(connection.stream),
        wifiProvider.overrideWithValue(() async => wifi),
      ],
      retry: (_, _) => null,
    );
    await container.read(sessionProvider.future);
    sync = container.read(syncServiceProvider.notifier);
  });
  tearDown(() async {
    container.dispose();
    await connection.close();
    await db.close();
    await root.delete(recursive: true);
  });

  test('sync refreshes metadata, pages, skips intact files, repairs and prunes deleted documents', () async {
    await Future.wait([sync.syncNow(), sync.syncNow()]);
    final first = container.read(syncServiceProvider);
    expect(first.error, isNull);
    expect(first.checked, 2);
    expect(downloads, 2);
    expect((await db.get('a', 'statistics'))!.value, containsPair('documents_total', 2));
    expect((await db.get('a', 'labels.tags'))!.value, isEmpty);
    final one = File((await db.offline('a', 1))!.path);
    final two = File((await db.offline('a', 2))!.path);
    expect(one.path, endsWith('/offline/a/1.pdf'));
    expect(two.path, endsWith('/offline/a/2.jpg'));
    await sync.syncNow();
    expect(downloads, 2);
    await one.delete();
    await sync.syncNow(repair: true);
    expect(downloads, 3);
    ids = [1];
    modified = '2026-01-02T10:00:00Z';
    await sync.syncNow();
    expect(await one.readAsBytes(), [1, 4]);
    expect(await two.exists(), isFalse);
    expect(await db.offline('a', 2), isNull);
    expect(await db.get('a', offlineKey(2)), isNull);
    expect((await db.logs('a')).first['message'], 'complete');
  });

  test('Keep offline stores one document, sync keeps it current, removing it sticks', () async {
    final settings = container.read(appSettingsProvider.notifier);
    await settings.update((s) => s.copyWith(offlineEnabled: false, offlineAutoDownload: false));
    wifi = false; // an explicit "Keep offline" ignores the Wi-Fi-only rule
    await sync.keepOffline(
      Document(id: 2, title: 'Résumé', modified: DateTime.parse(modified), originalFileName: 'doc.jpg'),
    );
    expect(container.read(appSettingsProvider).offlineEnabled, isTrue, reason: 'keeping a document turns storage on');
    expect(downloads, 1);
    expect(await db.offline('a', 1), isNull);
    final two = File((await db.offline('a', 2))!.path);
    expect(await two.exists(), isTrue);
    expect((await db.get('a', offlineKey(2)))!.value, containsPair('title', 'Résumé'));
    expect(await container.read(offlineIdsProvider.future), {2});

    wifi = true;
    await sync.syncNow();
    expect(downloads, 1, reason: 'intact copy, other documents are not fetched');
    modified = '2026-02-01T10:00:00Z';
    await sync.syncNow();
    expect(downloads, 2, reason: 'a changed document is refreshed');
    expect(await db.offline('a', 1), isNull);

    await sync.dropOffline(2);
    expect(await db.offline('a', 2), isNull);
    expect(await db.get('a', offlineKey(2)), isNull);
    expect(await two.exists(), isFalse);
    expect(await container.read(offlineIdsProvider.future), isEmpty);
    modified = '2026-03-01T10:00:00Z';
    await sync.syncNow();
    expect(downloads, 2, reason: 'a removed copy is not downloaded again');
  });

  test('Wi-Fi policy gates downloads, and manual repair works with automatic downloading off', () async {
    wifi = false;
    await sync.syncNow();
    expect(container.read(syncServiceProvider).phase, SyncPhase.wifiRequired);
    expect(downloads, 0);
    wifi = true;
    await container.read(appSettingsProvider.notifier).update((s) => s.copyWith(offlineAutoDownload: false));
    await sync.syncNow();
    expect(downloads, 0);
    await sync.syncNow(repair: true);
    expect(downloads, 2);
  });

  test('leaving Wi-Fi cancels an active download without replacing the good copy', () async {
    await sync.syncNow();
    final one = (await db.offline('a', 1))!;
    modified = '2026-03-01T10:00:00Z';
    adapter.on('GET', '/api/documents/1/download/', (r) {
      wifi = false;
      connection.add(false);
      return FakeResponse(200, bytes: [9, 9]);
    });
    await sync.syncNow();
    expect(container.read(syncServiceProvider).phase, SyncPhase.wifiRequired);
    expect(await File(one.path).readAsBytes(), [1, 1]);
    expect((await db.offline('a', 1))!.modified, one.modified);
    expect(connection.hasListener, isFalse);
  });

  test('failed replacements and incomplete listings preserve the last good copy', () async {
    await sync.syncNow();
    final one = File((await db.offline('a', 1))!.path);
    modified = '2026-01-03T10:00:00Z';
    adapter.on('GET', '/api/documents/1/download/', (_) => FakeResponse(500));
    await sync.syncNow();
    expect(container.read(syncServiceProvider).phase, SyncPhase.failed);
    expect(await one.readAsBytes(), [1, 1]);
    adapter.on('GET', '/api/documents/', (_) => FakeResponse(200, json: {'count': 2, 'results': []}));
    await sync.syncNow();
    expect(container.read(syncServiceProvider).phase, SyncPhase.failed);
    expect((await db.offlineDocs('a')).length, 2);
    expect(await one.exists(), isTrue);
  });

  test('ZIP contains files and per-document JSON, storage usage and deletion are scoped to one account', () async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await sync.syncNow();
    final target = File('${root.path}/export.zip');
    expect(await writeOfflineZip(db, 'a', target), 2);
    final zip = ZipDecoder().decodeBytes(await target.readAsBytes());
    expect(zip.findFile('documents/1.pdf')!.content, [1, 1]);
    expect(zip.findFile('documents/2.jpg')!.content, [2, 2]);
    final meta = jsonDecode(utf8.decode(zip.findFile('metadata/1.json')!.content));
    expect(meta['title'], 'Résumé');
    expect(meta['id'], 1);
    await (await ThumbnailCache.fileFor('a', 1, '')).writeAsBytes([1, 2, 3]);
    await (await ThumbnailCache.fileFor('b', 1, '')).writeAsBytes([4]);
    await db.put('b', 'test', 'ä');
    expect(await container.read(storageUsageProvider.future), 7 + await db.cacheSizeBytes(accountId: 'a'));
    await db.raw.insert('upload_queue', {
      'id': 'pending',
      'account_id': 'a',
      'file_path': 'incoming.pdf',
      'file_name': 'incoming.pdf',
      'metadata': '{}',
      'created_at': 1,
      'state': 'queued',
    });
    await clearLocalData(db, root, 'a');
    expect((await db.raw.query('upload_queue')).single['id'], 'pending');
    expect(await db.logs('a'), isEmpty);
    expect(await ThumbnailCache.sizeBytes(), 1);
    expect(await db.cacheSizeBytes(), 4);
    expect(await offlineDirectory(root, 'a').exists(), false);
    expect(await db.offlineDocs('a'), isEmpty);
  });
}
