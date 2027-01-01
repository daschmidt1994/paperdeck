import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/accounts/account_store.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/documents_provider/documents_provider_service.dart';
import 'package:paperdeck/features/documents_provider/provider_channel.dart';
import 'package:paperdeck/features/documents_provider/provider_ids.dart';
import 'package:paperdeck/features/pick/pick_bridge.dart';
import 'package:paperdeck/features/pick/picked_files.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/fake_adapter.dart';

Map<String, dynamic> _doc(int id, String title, {String mime = 'application/pdf', String? archived}) => {
  'id': id,
  'title': title,
  'mime_type': mime,
  'original_file_name': mime == 'image/png' ? 'photo.png' : 'scan.pdf',
  'archived_file_name': archived,
  'modified': '2026-03-0${id}T10:00:00Z',
  'tags': <int>[],
};

FakeResponse _page(List<Map<String, dynamic>> results) =>
    FakeResponse(200, json: {'count': results.length, 'results': results});

final _offline = throwsA(isA<ProviderException>().having((e) => e.error, 'error', ProviderError.offline));
final _notFound = throwsA(isA<ProviderException>().having((e) => e.error, 'error', ProviderError.notFound));

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late CacheDb db;
  late AccountStore store;
  late FakeAdapter adapter;
  late AppSettings settings;
  late DateTime time;
  late int clients;
  late DocumentsProviderService service;

  /// Like an unreachable server.
  void goOffline() => adapter.routes.updateAll(
    (_, _) =>
        (r) => throw DioException.connectionError(requestOptions: r.options, reason: 'offline'),
  );

  Future<void> addAccount(String id, {String? name}) => store.save(
    ServerAccount(id: id, baseUrl: 'https://$id.example.com', username: 'test', displayName: name),
    secrets: AccountSecrets(token: 'token-$id'),
  );

  Future<String> keepOffline(int id, {Object? metadata}) async {
    final file = File(p.join(dir.path, '$id.pdf'))..writeAsBytesSync([9, 9, 9]);
    await db.putOffline('a', id, file.path, 3, '2026-01-01T00:00:00Z');
    if (metadata != null) await db.put('a', 'offline.$id', metadata);
    return file.path;
  }

  List<Object?> column(Map<String, Object?> listing, String key) => [
    for (final row in listing['rows']! as List<ProviderRow>) row[key],
  ];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('docprovider');
    db = await CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfi);
    store = AccountStore(MemorySecureKeyValue());
    await addAccount('a');
    settings = const AppSettings();
    time = DateTime.now();
    clients = 0;
    adapter = FakeAdapter()
      ..on(
        'GET',
        '/api/documents/',
        (_) => _page([
          _doc(3, 'Invoice: March/2026'),
          _doc(2, 'Letter', mime: 'image/png', archived: 'letter.pdf'),
          _doc(1, 'Photo', mime: 'image/png'),
        ]),
      )
      ..on('GET', '/api/documents/3/', (_) => FakeResponse(200, json: _doc(3, 'Invoice: March/2026')))
      ..on('GET', '/api/documents/3/download/', (_) => FakeResponse(200, bytes: [1, 2]))
      ..on('GET', '/api/documents/3/thumb/', (_) => FakeResponse(200, bytes: [7]))
      ..on(
        'GET',
        '/api/tags/',
        (_) => _page([
          {'id': 5, 'name': 'new', 'is_inbox_tag': true},
          {'id': 6, 'name': 'Car'},
        ]),
      )
      ..on(
        'GET',
        '/api/saved_views/',
        (_) => _page([
          {
            'id': 8,
            'name': 'Taxes',
            'sort_field': 'title',
            'sort_reverse': false,
            'filter_rules': [
              {'rule_type': 6, 'value': '6'},
            ],
          },
        ]),
      );
    service = DocumentsProviderService(
      store: store,
      clientFor: (account) async {
        clients++;
        final dio = fakeDio(adapter);
        return PaperlessClient(baseUrl: dio.options.baseUrl, token: '', dio: dio);
      },
      settings: () async => settings,
      database: () async => db,
      cache: () async => dir,
      now: () => time,
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  group('roots', () {
    // Always there: the picker's "Recent" screen asks only the roots it knew before the first scan.
    const scans = {'id': 'scans', 'documentId': 'scans', 'summary': null, 'local': true};

    test('one per signed-in account, told apart only when there are several, and one for scans', () async {
      expect(await service.roots(), [
        {'id': 'a', 'documentId': 'a/root', 'summary': null},
        scans,
      ]);
      await addAccount('b', name: 'Office');
      expect((await service.roots()).map((r) => r['summary']), ['a.example.com', 'Office', null]);
    });

    test('none without an account or its token', () async {
      await store.remove('a');
      expect(await service.roots(), isEmpty);
      await store.save(const ServerAccount(id: 'c', baseUrl: 'https://c.example.com', username: ''));
      expect(await service.roots(), isEmpty);
    });

    for (final (name, locked) in [
      ('app lock', const AppSettings(biometricLock: true)),
      ('setting off', const AppSettings(showInFilePicker: false)),
    ]) {
      test('$name hides the roots and refuses ids known from before', () async {
        await keepOffline(3);
        await service.children('a/recent');
        adapter.requests.clear();
        settings = locked;
        expect(await service.roots(), isEmpty);
        await expectLater(service.children('a/root'), _notFound);
        await expectLater(service.recent('a'), _notFound);
        await expectLater(service.search('a', 'x'), _notFound);
        await expectLater(service.document('a/doc/3'), _notFound);
        await expectLater(service.open('a/doc/3'), _notFound);
        await expectLater(service.thumbnail('a/doc/3'), _notFound);
        expect(await service.isChild('a/root', 'a/doc/3'), isFalse);
        expect(adapter.requests, isEmpty);
      });
    }
  });

  group('ids', () {
    test('round trip', () {
      for (final raw in ['a-1_B/root', 'a/recent', 'a/tags', 'a/tag/7', 'a/view/1', 'a/doc/42']) {
        expect(ProviderId.parse(raw).toString(), raw);
      }
    });

    test('everything else is rejected', () async {
      for (final raw in [
        '',
        'a',
        'a/',
        'a/doc',
        'a/doc/',
        'a/doc/0',
        'a/doc/-1',
        'a/doc/1x',
        'a/doc/1/2',
        'a/doc/1\n',
        'a/doc/99999999999999999999',
        'a/root/1',
        'a/secret',
        '../a/doc/1',
        'a b/doc/1',
      ]) {
        expect(ProviderId.parse(raw), isNull, reason: raw);
        await expectLater(service.open(raw), _notFound, reason: raw);
        await expectLater(service.children(raw), _notFound, reason: raw);
      }
      await expectLater(service.open('other/doc/3'), _notFound);
      await expectLater(service.open('a/tag/5'), _notFound);
      await expectLater(service.children('a/doc/3'), _notFound);
      expect(adapter.requests, isEmpty);
    });
  });

  group('folders', () {
    test('the top level has an inbox only with an inbox tag', () async {
      expect(column(await service.children('a/root'), 'id'), [
        'a/recent',
        'a/inbox',
        'a/offline',
        'a/tags',
        'a/correspondents',
        'a/types',
        'a/views',
      ]);
      await db.put('a', 'labels.tags', [
        {'id': 6, 'name': 'Car'},
      ]);
      expect(column(await service.children('a/root'), 'node'), isNot(contains('inbox')));
    });

    test('labels are sorted by name; offline the stored list is used', () async {
      final tags = await service.children('a/tags');
      expect(column(tags, 'name'), ['Car', 'new']);
      expect(column(tags, 'id'), ['a/tag/6', 'a/tag/5']);

      goOffline();
      expect(await service.children('a/tags'), {'rows': isEmpty, 'error': 'offline'});
      await db.put('a', 'labels.tags', [
        {'id': 6, 'name': 'Car'},
      ]);
      expect(column(await service.children('a/tags'), 'name'), ['Car']);
      expect((await service.document('a/tag/6'))['name'], 'Car');
    });

    test('each folder asks for its documents, newest first', () async {
      Future<Map<String, dynamic>> query(String id) async {
        adapter.requests.clear();
        await service.children(id);
        return adapter.requests.lastWhere((r) => r.path == '/api/documents/').query;
      }

      expect(await query('a/recent'), allOf(containsPair('ordering', '-added'), containsPair('page_size', '50')));
      expect(await query('a/inbox'), containsPair('is_in_inbox', 'true'));
      expect(
        await query('a/tag/5'),
        allOf(containsPair('tags__id__all', '5'), containsPair('ordering', '-added'), containsPair('page_size', '100')),
      );
      expect(await query('a/correspondent/4'), containsPair('correspondent__id__in', '4'));
      expect(await query('a/type/2'), containsPair('document_type__id__in', '2'));
      expect(await query('a/view/8'), allOf(containsPair('tags__id__all', '6'), containsPair('ordering', 'title')));
      await expectLater(service.document('a/view/9'), _notFound);
    });

    test('documents are named after their title and have the type that is delivered', () async {
      final recent = await service.recent('a');
      expect(recent['error'], isNull);
      expect(column(recent, 'id'), ['a/doc/3', 'a/doc/2', 'a/doc/1']);
      expect(column(recent, 'name'), ['Invoice_ March_2026.pdf', 'Letter.pdf', 'Photo.png']);
      expect(column(recent, 'mimeType'), ['application/pdf', 'application/pdf', 'image/png']);
      expect(column(recent, 'size'), [null, null, null]);
      expect(column(recent, 'modified').first, DateTime.utc(2026, 3, 3, 10).millisecondsSinceEpoch);
    });

    test('search is the full-text search', () async {
      expect(column(await service.search('a', 'invoice'), 'id'), hasLength(3));
      expect(adapter.requests.single.query, allOf(containsPair('text', 'invoice'), containsPair('page_size', '50')));
      expect((await service.search('a', '  '))['rows'], isEmpty);
      expect(adapter.requests, hasLength(1));
    });

    test('the offline folder works without network, newest first, and skips missing files', () async {
      goOffline();
      await keepOffline(1, metadata: {..._doc(1, 'Old'), 'added': '2025-01-01T00:00:00Z'});
      await keepOffline(2, metadata: {..._doc(2, 'New'), 'added': '2026-02-01T00:00:00Z'});
      await keepOffline(4); // Kept before metadata was stored.
      File(await keepOffline(5)).deleteSync();
      final rows = await service.children('a/offline');
      expect(rows['error'], isNull);
      expect(column(rows, 'name'), ['New.pdf', '4.pdf', 'Old.pdf']);
      expect(column(rows, 'id'), ['a/doc/2', 'a/doc/4', 'a/doc/1']);
      expect(column(rows, 'size'), [3, 3, 3]);
      expect(await service.document('a/doc/1'), allOf(containsPair('name', 'Old.pdf'), containsPair('size', 3)));
      expect(adapter.requests, isEmpty);
    });

    test('an unreachable server or a rejected token gives an empty folder with a reason', () async {
      adapter.on('GET', '/api/documents/', (_) => FakeResponse(401, json: {'detail': 'Invalid token.'}));
      expect(await service.children('a/recent'), {'rows': isEmpty, 'error': 'auth'});
      goOffline();
      expect(await service.children('a/recent'), {'rows': isEmpty, 'error': 'offline'});
      await expectLater(service.document('a/doc/3'), _offline);
    });
  });

  test('isChild follows the tree and asks the server about unknown documents', () async {
    expect(await service.isChild('a/root', 'a/tag/5'), isTrue);
    expect(await service.isChild('a/root', 'a/doc/3'), isTrue);
    expect(await service.isChild('a/tags', 'a/tag/5'), isTrue);
    expect(await service.isChild('a/tags', 'a/type/5'), isFalse);
    expect(await service.isChild('a/tag/5', 'a/tag/6'), isFalse);
    expect(await service.isChild('a/recent', 'a/root'), isFalse);
    expect(await service.isChild('a/root', 'b/doc/3'), isFalse);
    expect(await service.isChild('a/root', 'nonsense'), isFalse);
    expect(adapter.requests, isEmpty);

    await service.children('a/tag/5');
    adapter.requests.clear();
    expect(await service.isChild('a/tag/5', 'a/doc/3'), isTrue);
    expect(adapter.requests, isEmpty, reason: 'listed a moment ago');

    adapter.on('GET', '/api/documents/', (_) => _page([]));
    expect(await service.isChild('a/tag/5', 'a/doc/77'), isFalse);
    expect(adapter.requests.single.query, allOf(containsPair('id__in', '77'), containsPair('tags__id__all', '5')));
    goOffline();
    expect(await service.isChild('a/tag/5', 'a/doc/78'), isFalse);
  });

  group('scans on this device', () {
    Future<PickedFile> keepScan(String title, {String mime = 'application/pdf'}) async => (await PickedDirectory.create(
      dir,
      scan: true,
    )).write(Uint8List.fromList([1, 2, 3]), title: title, mimeType: mime);

    test('are listed newest first, without asking the server', () async {
      expect(await service.recent('scans'), {'rows': isEmpty, 'error': null});
      final older = await keepScan('Scan 1');
      File(older.path).setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 5)));
      final newer = await keepScan('Scan 2', mime: 'image/jpeg');
      // A document picked earlier is no scan.
      await (await PickedDirectory.create(dir)).write(Uint8List(1), title: 'Invoice', mimeType: 'application/pdf');

      final recent = await service.recent('scans');
      expect(recent['error'], isNull);
      expect(column(recent, 'name'), ['Scan 2.jpg', 'Scan 1.pdf']);
      expect(column(recent, 'size'), [3, 3]);
      expect(column(recent, 'thumbnail'), [true, false]);
      expect(await service.children('scans'), recent);

      final [image, pdf] = column(recent, 'id').cast<String>();
      expect(await service.open(pdf), older.path);
      expect(await service.thumbnail(image), newer.path);
      await expectLater(service.thumbnail(pdf), _notFound);
      expect(await service.document(pdf), containsPair('name', 'Scan 1.pdf'));
      expect(await service.document('scans'), containsPair('node', 'scans'));
      expect(await service.isChild('scans', pdf), isTrue);
      expect(await service.isChild('scans', 'a/doc/3'), isFalse);
      expect(await service.isChild('a/root', pdf), isFalse);

      time = time.add(const Duration(hours: 13));
      expect(column(await service.recent('scans'), 'id'), isEmpty);
      await expectLater(service.open(pdf), _notFound);
      expect(adapter.requests, isEmpty);
    });

    test('ids never become paths', () async {
      await keepScan('Scan');
      File(p.join(dir.path, 'secret.pdf')).writeAsBytesSync([1]);
      for (final raw in ['scans/', 'scans/../secret.pdf', 'scans/../../secret.pdf', 'scans/x/Scan.pdf', 'scans/root']) {
        await expectLater(service.open(raw), _notFound, reason: raw);
        expect(await service.isChild('scans', raw), isFalse, reason: raw);
      }
    });

    for (final (name, locked) in [
      ('app lock', const AppSettings(biometricLock: true)),
      ('setting off', const AppSettings(showInFilePicker: false)),
    ]) {
      test('$name hides them', () async {
        await keepScan('Scan');
        final id = column(await service.children('scans'), 'id').single! as String;
        settings = locked;
        expect(await service.roots(), isEmpty);
        await expectLater(service.recent('scans'), _notFound);
        await expectLater(service.document('scans'), _notFound);
        await expectLater(service.open(id), _notFound);
        expect(await service.isChild('scans', id), isFalse);
      });
    }
  });

  group('open', () {
    test('uses the offline copy without asking the server', () async {
      final path = await keepOffline(3);
      expect(await service.open('a/doc/3'), path);
      expect(adapter.requests, isEmpty);
    });

    test('downloads the archived version once and removes it after an unused day', () async {
      final path = await service.open('a/doc/3');
      expect(p.dirname(path), p.join(dir.path, 'provider', 'a'));
      expect(p.extension(path), '.pdf');
      expect(File(path).readAsBytesSync(), [1, 2]);
      expect(await service.open('a/doc/3'), path);
      final downloads = adapter.requests.where((r) => r.path.endsWith('/download/'));
      expect(downloads.single.query, isNot(contains('original')));

      time = time.add(const Duration(days: 2));
      final thumbnail = await service.thumbnail('a/doc/3');
      expect(File(thumbnail).readAsBytesSync(), [7]);
      expect(File(path).existsSync(), isFalse);
    });

    test('a failed download leaves nothing behind', () async {
      adapter.on('GET', '/api/documents/3/download/', (_) => FakeResponse(200, bytes: []));
      await expectLater(service.open('a/doc/3'), throwsA(isA<ProviderException>()));
      goOffline();
      await expectLater(service.open('a/doc/3'), _offline);
      expect(Directory(p.join(dir.path, 'provider', 'a')).listSync(), isEmpty);
    });

    test('simultaneous calls share one client, new credentials get a new one', () async {
      await Future.wait([for (var i = 0; i < 5; i++) service.thumbnail('a/doc/3')]);
      expect(clients, 1);
      await store.save((await store.accounts()).single, secrets: const AccountSecrets(token: 'new'));
      await service.recent('a');
      expect(clients, 2);
    });
  });

  test('the channel answers with plain values and bare error codes', () async {
    final handler = ProviderChannelHandler(service);
    expect(await handler.handle(const MethodCall('roots')), hasLength(2));
    expect(await handler.handle(const MethodCall('children', {'id': 'a/tags'})), containsPair('error', null));
    expect(await handler.handle(const MethodCall('isChild', {'parent': 'a/root', 'child': 'a/doc/3'})), isTrue);
    expect(await handler.handle(const MethodCall('open', {'id': 'a/doc/3', 'request': 1})), endsWith('.pdf'));
    expect(await handler.handle(const MethodCall('cancel', {'request': 1})), isNull);
    Matcher fails(String code) => throwsA(
      isA<PlatformException>().having((e) => e.code, 'code', code).having((e) => e.message, 'message', isNull),
    );
    await expectLater(handler.handle(const MethodCall('open', {'id': 'nonsense', 'request': 2})), fails('notFound'));
    await expectLater(handler.handle(const MethodCall('document')), fails('failed'));
    await expectLater(handler.handle(const MethodCall('unknown')), throwsA(isA<MissingPluginException>()));
  });

  test('the database opens read-only next to the connection of the app', () async {
    final path = p.join(dir.path, 'cache.db');
    expect(await CacheDb.openReadOnly(path, factory: databaseFactoryFfi), isNull);
    final app = await CacheDb.open(path, factory: databaseFactoryFfi);
    addTearDown(app.close);
    await app.put('a', 'labels.tags', [1]);
    final reader = (await CacheDb.openReadOnly(path, factory: databaseFactoryFfi))!;
    await app.put('a', 'labels.types', [2]);
    expect(await reader.getPrefix('a', 'labels.'), {
      'labels.tags': [1],
      'labels.types': [2],
    });
    await expectLater(reader.put('a', 'x', 1), throwsA(isA<DatabaseException>()));
    await reader.close();
    expect((await app.get('a', 'labels.tags'))?.value, [1]);
  });
}
