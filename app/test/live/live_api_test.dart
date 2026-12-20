// Read-only smoke test against a real Paperless-ngx server. Skipped unless both variables are set:
//   PAPERLESS_TEST_URL=https://paperless.example.com PAPERLESS_TEST_TOKEN=... flutter test test/live
// Never writes anything to the server.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/document_query.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';

void main() {
  final url = Platform.environment['PAPERLESS_TEST_URL'];
  final token = Platform.environment['PAPERLESS_TEST_TOKEN'];
  final skip = (url == null || token == null) ? 'PAPERLESS_TEST_URL / PAPERLESS_TEST_TOKEN not set' : null;

  late PaperlessClient client;

  setUpAll(() async {
    if (skip != null) return;
    final info = await PaperlessClient.probe(baseUrl: url!, token: token!);
    client = PaperlessClient(baseUrl: url, token: token, apiVersion: info.apiVersion);
  });

  test('offline sync can page through ordered document metadata', () async {
    final page = await client.offlineMetadata(page: 1);
    expect(page.count, greaterThanOrEqualTo(page.results.length));
    expect(page.results.every((doc) => doc.id > 0 && doc.modified != null), isTrue);
    expect(page.results.map((doc) => doc.id), orderedEquals(page.results.map((doc) => doc.id).toList()..sort()));
    if (client.apiVersion >= 10) expect(page.results.every((doc) => doc.content == null), isTrue);
  }, skip: skip);

  test('trash listing is paginated', () async {
    final trash = await client.trash();
    expect(trash.count, greaterThanOrEqualTo(trash.results.length));
    expect(trash.results.every((doc) => doc.id > 0), isTrue);
  }, skip: skip);

  test('statistics, labels, custom fields, saved views', () async {
    final stats = await client.statistics();
    expect(stats.documentsTotal, greaterThanOrEqualTo(0));
    for (final kind in LabelKind.values) {
      await client.labels(kind);
    }
    await client.customFields();
    await client.savedViews();
  }, skip: skip);

  test('document list, detail, thumbnail, full text search', () async {
    final page = await client.documents(DocumentQuery.empty, pageSize: 5);
    if (page.results.isEmpty) return;
    final doc = await client.document(page.results.first.id);
    expect(doc.id, page.results.first.id);
    final thumb = await client.thumbnail(doc.id);
    expect(thumb, isNotEmpty);
    final word = doc.title.split(RegExp(r'\s+')).firstWhere((w) => w.length > 3, orElse: () => doc.title);
    final hits = await client.documents(DocumentQuery(text: word, fullText: true), pageSize: 3);
    expect(hits.count, greaterThanOrEqualTo(0));
    await client.notes(doc.id);
    await client.tasks();
  }, skip: skip);
}
