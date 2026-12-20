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
    final page = await client.documents(DocumentQuery.empty, pageSize: 5, summaryOnly: true);
    if (page.results.isEmpty) return;
    final doc = await client.document(page.results.first.id);
    expect(doc.id, page.results.first.id);
    expect(page.results.first.title == doc.title, isTrue);
    expect(page.results.first.hasArchive, doc.hasArchive);
    expect(page.results.first.content == null, isTrue);
    final thumb = await client.thumbnail(doc.id);
    expect(thumb, isNotEmpty);
    final word = doc.title.split(RegExp(r'\s+')).firstWhere((w) => w.length > 3, orElse: () => doc.title);
    final hits = await client.documents(
      DocumentQuery(text: word, fullText: true, sortField: SortField.score),
      pageSize: 3,
      summaryOnly: true,
    );
    expect(hits.count, greaterThanOrEqualTo(0));
    expect(hits.results.every((d) => d.searchHit != null && d.id > 0), isTrue);
    await client.notes(doc.id);
    await client.tasks();
  }, skip: skip);

  test('document metadata, suggestions, ASN and autocomplete are readable', () async {
    final page = await client.documents(const DocumentQuery(sortField: SortField.added), truncateContent: false);
    expect(page.results.length, lessThanOrEqualTo(25));
    expect(await client.nextAsn(), isNotNull);
    await client.autocomplete('doc');
    if (page.results.isEmpty) return;
    final id = page.results.first.id;
    final meta = await client.metadata(id);
    expect(meta.containsKey('original_mime_type'), isTrue);
    final suggestions = await client.suggestions(id);
    expect(suggestions.keys, containsAll(['tags', 'dates', 'correspondents', 'document_types', 'storage_paths']));
  }, skip: skip);
}
