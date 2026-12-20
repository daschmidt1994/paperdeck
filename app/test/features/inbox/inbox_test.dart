import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/data/repository.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/inbox/inbox_providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../helpers/fake_adapter.dart';

void main() {
  test('navigation count follows statistics, including a missing inbox', () async {
    int? count;
    final container = ProviderContainer.test(
      overrides: [
        statisticsProvider.overrideWith((_) async => Cached(Statistics(documentsTotal: 7, documentsInbox: count))),
      ],
    );
    expect(await container.read(inboxCountProvider.future), 0);
    count = 4;
    container.invalidate(statisticsProvider);
    expect(await container.read(inboxCountProvider.future), 4);
  });

  test('caches the first inbox page per account and flags a network fallback', () async {
    sqfliteFfiInit();
    final db = await CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfi);
    addTearDown(db.close);
    final adapter = FakeAdapter();
    final dio = fakeDio(adapter);
    final client = PaperlessClient(baseUrl: dio.options.baseUrl, token: '', dio: dio);
    addTearDown(client.close);
    final container = ProviderContainer.test(
      overrides: [
        clientProvider.overrideWithValue(client),
        activeAccountProvider.overrideWithValue(ServerAccount(id: 'a', baseUrl: client.baseUrl, username: 'test')),
        cacheDbProvider.overrideWithValue(db),
      ],
    );
    adapter.on(
      'GET',
      '/api/documents/',
      (_) => FakeResponse(
        200,
        json: {
          'count': 10,
          'next': 'page2',
          'results': [
            {'id': 42, 'title': 'Invoice'},
          ],
        },
      ),
    );
    container.listen(inboxProvider, (_, _) {});
    expect((await container.read(inboxProvider.future)).fromCache, isFalse);
    expect(await db.get('a', 'inbox.page1'), isNotNull);
    expect(await db.get('b', 'inbox.page1'), isNull);
    adapter.on('GET', '/api/documents/', (_) => throw const SocketException('offline'));
    final cached = await container.refresh(inboxProvider.future);
    expect(cached.fromCache, isTrue);
    expect(cached.data.results.single.id, 42);
    expect(cached.data.count, 10);
    expect(cached.data.hasMore, isFalse);
  });

  test('verifies a swipe and Undo on the document if task status is forbidden', () async {
    final adapter = FakeAdapter();
    final dio = fakeDio(adapter);
    final client = PaperlessClient(baseUrl: dio.options.baseUrl, token: '', dio: dio);
    addTearDown(client.close);
    adapter.on('POST', '/api/documents/bulk_edit/', (_) => FakeResponse(200, json: {'result': 'OK', 'task_id': 'abc'}));
    adapter.on('GET', '/api/tasks/', (_) => FakeResponse(403));
    final tags = [1];
    adapter.on('GET', '/api/documents/5/', (_) => FakeResponse(200, json: {'id': 5, 'tags': tags}));
    expect(await editInboxTags(client, [5], [2]), TaskStatus.success);
    expect(await editInboxTags(client, [5], [2], undo: true), TaskStatus.pending);
    tags.add(2);
    expect(await editInboxTags(client, [5], [2], undo: true), TaskStatus.success);
  });

  test('checks the queued task before reporting that tags were changed', () async {
    final adapter = FakeAdapter();
    final dio = fakeDio(adapter);
    final client = PaperlessClient(baseUrl: dio.options.baseUrl, token: '', dio: dio);
    addTearDown(client.close);
    adapter.on('POST', '/api/documents/bulk_edit/', (_) => FakeResponse(200, json: {'result': 'OK', 'task_id': 'abc'}));
    adapter.on(
      'GET',
      '/api/tasks/',
      (_) => FakeResponse(
        200,
        json: [
          {'task_id': 'abc', 'status': 'failure'},
        ],
      ),
    );
    expect(await editInboxTags(client, [5], [2]), TaskStatus.failure);
    expect(adapter.requests.last.query['task_id'], 'abc');
  });
}
