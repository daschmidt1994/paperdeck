import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/api_exception.dart';
import 'package:paperdeck/core/api/paperless_client.dart';

import '../helpers/fake_adapter.dart';

void main() {
  final adapter = FakeAdapter();
  PaperlessClient client(int api, String? release) => PaperlessClient(
    baseUrl: 'https://example.com',
    token: '',
    apiVersion: api,
    serverVersion: release,
    dio: fakeDio(adapter),
  );

  test('distinguishes releases sharing the same API number', () {
    expect(client(2, null).supportsShareLinks, isFalse);
    expect(client(3, '1.17.4').supportsShareLinks, isFalse);
    expect(client(3, '2.0.0').supportsShareLinks, isTrue);
    expect(client(5, '2.6.0').supportsMerge, isFalse);
    expect(client(5, '2.7.0').supportsMerge, isTrue);
    expect(client(5, '2.9.0').supportsDeleteOriginals, isFalse);
    expect(client(5, '2.10.0').supportsDeleteOriginals, isTrue);
    expect(client(6, null).supportsMerge, isTrue);
  });

  test('does not send unsupported or invalid merge requests', () async {
    for (final call in [
      client(4, null).mergeDocuments([1, 2]),
      client(5, '2.9.0').mergeDocuments([1, 2], deleteOriginals: true),
      client(10, null).mergeDocuments([2, 2]),
      client(10, null).mergeDocuments([1, 2], metadataDocumentId: 3),
    ]) {
      await expectLater(call, throwsA(isA<ApiException>()));
    }
    expect(adapter.requests, isEmpty);
  });

  test('preserves a plain-text share link denial', () async {
    adapter.on('GET', '/api/documents/1/share_links/', (_) => FakeResponse(403, bytes: 'Permission denied'.codeUnits));
    await expectLater(
      client(10, null).shareLinks(1),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', 'Permission denied')),
    );
  });
}
