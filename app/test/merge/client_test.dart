import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/paperless_client.dart';

import '../helpers/fake_adapter.dart';

void main() {
  for (var version = 5; version <= 10; version++) {
    test('API $version preserves order and sends supported merge options', () async {
      final adapter = FakeAdapter();
      final client = PaperlessClient(
        baseUrl: 'https://example.com',
        token: '',
        apiVersion: version,
        serverVersion: version == 5 ? '2.7.0' : null,
        dio: fakeDio(adapter),
      );
      final dedicated = version == 10;
      adapter.on(
        'POST',
        dedicated ? '/api/documents/merge/' : '/api/documents/bulk_edit/',
        (_) => FakeResponse(200, json: {'result': 'OK', if (dedicated) 'task_id': 'job'}),
      );
      expect(
        await client.mergeDocuments([9, 2], metadataDocumentId: 2, deleteOriginals: version > 5),
        dedicated ? 'job' : null,
      );
      final options = {'metadata_document_id': 2, if (version > 5) 'delete_originals': true};
      expect(jsonDecode(adapter.requests.single.body!), {
        'documents': [9, 2],
        if (dedicated) ...options else ...{'method': 'merge', 'parameters': options},
      });
    });
  }
}
