import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/push/notification_tap.dart';
import 'package:paperdeck/features/push/push_server_client.dart';
import 'package:paperdeck/features/push/push_server_store.dart';

import '../helpers/fake_adapter.dart';

PushServerConnection connection(String instance) => PushServerConnection(
  url: 'https://push.example.com/$instance',
  apiToken: 't',
).registered(instance, 'device-$instance', 'fcm', null);

void main() {
  late List<String> marked;
  late FakeAdapter adapter;

  setUp(() {
    marked = [];
    adapter = FakeAdapter();
    for (final path in ['one', 'two']) {
      for (final id in ['a', 'b']) {
        adapter.on('POST', '/$path/api/v1/events/$id/read', (r) {
          marked.add('$path/$id');
          return FakeResponse(200, json: <String, dynamic>{});
        });
      }
    }
  });

  Future<bool> tap(Json data) => markTappedRead(data, [
    connection('one'),
    connection('two'),
  ], (c) => PushServerClient(baseUrl: c.url, token: c.apiToken, dio: Dio()..httpClientAdapter = adapter));

  test('marks a tapped event on the server of its instance', () async {
    expect(await tap({'id': 'a', 'instance': 'two', 'type': 'document_added'}), isTrue);
    expect(marked, ['two/a']);
  });

  test('a summary marks all its events', () async {
    await tap({
      'type': 'group',
      'group': 'documents',
      'events': [
        {'id': 'a', 'instance': 'one'},
        {'id': 'b', 'instance': 'two'},
      ],
    });
    expect(marked, ['one/a', 'two/b']);
  });

  test('events without an instance are offered to every server', () async {
    await tap({'id': 'a', 'type': 'hidden'});
    expect(marked, ['one/a', 'two/a']);
  });

  test('hosted events and local update notifications have no server history', () async {
    expect(await tap({'src': 'hosted', 'event': 'a', 'instance': 'one'}), isFalse);
    expect(await tap({'type': 'app_update', 'id': 'app_update:0.1.15'}), isFalse);
    expect(marked, isEmpty);
  });

  test('a failing server does not throw', () async {
    expect(await tap({'id': 'unknown', 'instance': 'one'}), isFalse);
  });

  test('routes of single notifications and summaries', () {
    const accounts = {'one': 'acc', 'hosted': 'acc2'};
    const own = {'one'};
    String? route(Json data) => tapRoute(data, accounts, own);
    expect(route({'id': 'a', 'instance': 'one', 'doc': 4}), '/documents/4?account=acc');
    expect(route({'type': 'app_update', 'id': 'app_update:1.0.0'}), '/update');
    Json group(String name, List<Json> events) => {'type': 'group', 'group': name, 'events': events};
    expect(route(group('updates', [{}])), '/update');
    expect(route(group('documents', [{'instance': 'one', 'doc': 7}])), '/documents/7?account=acc');
    expect(route(group('documents', [{'instance': 'one'}, {'instance': 'one'}])), '/notifications');
    final hosted = {'src': 'hosted', 'instance': 'hosted', 'doc_id': '2'};
    expect(route(group('documents', [hosted, hosted])), '/documents');
  });
}
