import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';

import '../helpers/fake_adapter.dart';

void main() {
  const link = {'id': 42, 'slug': 'abc', 'created': '2026-01-03T08:20:00Z', 'expiration': null};
  for (final version in [3, 10]) {
    test('API $version lists, creates and revokes links with nullable expiration', () async {
      final adapter = FakeAdapter();
      final client = PaperlessClient(
        baseUrl: 'https://example.com',
        token: '',
        apiVersion: version,
        dio: fakeDio(adapter),
      );
      const detail = {...link, 'file_version': 'archive'};
      adapter.on(
        'GET',
        '/api/documents/7/share_links/',
        (_) => FakeResponse(200, json: [version == 3 ? link : detail]),
      );
      adapter.on('GET', '/api/share_links/42/', (_) => FakeResponse(200, json: detail));
      adapter.on('POST', '/api/share_links/', (_) => FakeResponse(201, json: detail));
      adapter.on('DELETE', '/api/share_links/42/', (_) => FakeResponse(204));
      final listed = (await client.shareLinks(7)).single;
      expect(listed.fileVersion, ShareFileVersion.archive);
      expect(listed.expiration, isNull);
      expect(listed.created.toUtc(), DateTime.utc(2026, 1, 3, 8, 20));
      final created = await client.createShareLink(7, expiration: null, fileVersion: ShareFileVersion.archive);
      expect(jsonDecode(adapter.requests.last.body!), {'document': 7, 'file_version': 'archive', 'expiration': null});
      expect(created.slug, 'abc');
      expect(created.expiration, isNull);
      await client.deleteShareLink(created.id);
      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.path, '/api/share_links/42/');
    });
  }
}
