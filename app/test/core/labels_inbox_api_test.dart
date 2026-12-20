import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/paperless_client.dart';

import '../helpers/fake_adapter.dart';

void main() {
  late FakeAdapter adapter;
  late PaperlessClient client;

  setUp(() {
    adapter = FakeAdapter();
    final dio = fakeDio(adapter);
    client = PaperlessClient(baseUrl: dio.options.baseUrl, token: '', dio: dio);
    addTearDown(client.close);
  });

  test('storage path test sends an integer document ID and decodes the JSON string', () async {
    adapter.on(
      'POST',
      '/api/storage_paths/test/',
      (_) => FakeResponse(200, json: '2026/Report.pdf'),
    );
    const template = '{{ created_year }}/{{ title }}';
    expect(await client.testStoragePath(template, 57), '2026/Report.pdf');
    expect(jsonDecode(adapter.requests.single.body!), {
      'path': template,
      'document': 57,
    });
  });

  test('all-page bulk edit is scoped to the inbox', () async {
    adapter.on(
      'POST',
      '/api/documents/bulk_edit/',
      (_) => FakeResponse(200, json: 'OK'),
    );
    await client.clearInboxTags([3, 5]);
    expect(jsonDecode(adapter.requests.single.body!), {
      'all': true,
      'filters': {'is_in_inbox': 'true'},
      'method': 'modify_tags',
      'parameters': {
        'add_tags': [],
        'remove_tags': [3, 5],
      },
    });
  });
}
