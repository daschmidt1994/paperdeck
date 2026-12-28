// Read-only smoke test against a real Paperless-ngx server. Skipped unless both variables are set:
//   PAPERLESS_TEST_URL=https://paperless.example.com PAPERLESS_TEST_TOKEN=... flutter test test/live
// Never writes anything to the server.
import 'dart:convert';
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

  test('offline views list every matching document id, also across pages', () async {
    final all = await client.documentIds(const DocumentQuery());
    expect(all.length, await client.countDocuments(const DocumentQuery()));
    for (final view in await client.savedViews()) {
      final query = DocumentQuery.fromSavedView(view);
      final ids = await client.documentIds(query);
      expect(ids.length, await client.countDocuments(query), reason: view.name);
      expect(all.containsAll(ids), isTrue);
    }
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

  test('inbox tags, newest-first inbox page and custom field options', () async {
    final stats = await client.statistics();
    final tags = await client.labels(LabelKind.tag);
    expect(tags.where((t) => t.isInboxTag).map((t) => t.id), unorderedEquals(stats.inboxTags));
    final page = await client.documents(const DocumentQuery(inInbox: true, sortField: SortField.added), pageSize: 5);
    DateTime? previous;
    for (final doc in page.results) {
      expect(doc.tags.any(stats.inboxTags.contains), isTrue);
      if (previous != null && doc.added != null) expect(doc.added!.isAfter(previous), isFalse);
      previous = doc.added;
    }
    final fields = await client.customFields();
    if (fields.isNotEmpty) {
      final id = fields.first.id;
      final query = DocumentQuery(customFieldQuery: jsonEncode([id, 'exists', true]));
      final filtered = await client.documents(query, pageSize: 5);
      for (final doc in filtered.results) {
        expect(doc.customFields.any((field) => field.field == id), isTrue);
      }
    }
    for (final field in fields) {
      if (field.dataType == CustomFieldType.select) {
        expect(field.selectOptions.map((o) => o.id).toSet().length, field.selectOptions.length);
      }
    }
  }, skip: skip);

  test('next ASN and task filters', () async {
    expect(await client.nextAsn(), greaterThanOrEqualTo(0));
    final tasks = await client.tasks(acknowledged: false);
    expect(tasks.every((t) => !t.acknowledged), isTrue);
    if (client.apiVersion >= 10) {
      const statuses = [TaskStatus.failure, TaskStatus.revoked];
      final failed = await client.taskPage(statuses: statuses, pageSize: 10, acknowledged: false);
      expect(failed.results.length, lessThanOrEqualTo(10));
      expect(failed.results.every((t) => statuses.contains(t.status)), isTrue);
    }
    if (tasks.isEmpty) return;
    final id = tasks.first.taskId;
    final matches = await client.tasks(taskId: id);
    expect(matches.any((t) => t.taskId == id), isTrue);
  }, skip: skip);

  test('document share links parse without exposing their URLs', () async {
    final page = await client.documents(DocumentQuery.empty, pageSize: 10, summaryOnly: true);
    final doc = page.results.where((d) => d.userCanChange).firstOrNull;
    if (doc == null) return;
    final links = await client.shareLinks(doc.id);
    expect(links.every((link) => link.id > 0 && link.slug.isNotEmpty), isTrue);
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

  test('the original PDF the page editor works on can be downloaded', () async {
    final docs = await client.documents(const DocumentQuery(), summaryOnly: true);
    final pdf = docs.results.where((doc) => doc.mimeType == 'application/pdf').firstOrNull;
    if (pdf == null) return markTestSkipped('No PDF document on the server');
    final dir = await Directory.systemTemp.createTemp('paperdeck-live-');
    try {
      final path = '${dir.path}/original.pdf';
      await client.downloadDocument(pdf.id, path, original: true);
      expect(String.fromCharCodes((await File(path).readAsBytes()).take(5)), '%PDF-');
    } finally {
      await dir.delete(recursive: true);
    }
  }, skip: skip);

  test('hosted push: version header, permissions, workflows and reminder queries are readable', () async {
    expect(await client.serverApiVersion(), greaterThanOrEqualTo(10));
    final user = await client.userPermissions();
    expect(user.username, isNotEmpty);
    expect(user.permissions, isNotNull);
    if (user.permissions!.contains('view_workflow')) {
      for (final workflow in await client.workflows()) {
        expect(workflow['actions'], isA<List<dynamic>>());
      }
    }
    final inbox = await client.reminderDocuments({'is_in_inbox': 'true'});
    expect(inbox.every((doc) => doc.added != null), isTrue);
    final field = (await client.customFields()).where((f) => f.dataType == CustomFieldType.date).firstOrNull;
    if (field != null) {
      await client.reminderDocuments({
        'custom_field_query': jsonEncode([
          field.id,
          'range',
          ['2000-01-01', '2100-01-01'],
        ]),
      });
    }
    final page = await client.documents(const DocumentQuery(), pageSize: 1, summaryOnly: true);
    if (page.results.isEmpty) return;
    final summary = await client.documentSummary(page.results.first.id);
    expect(summary?.title, page.results.first.title);
    final correspondent = summary?.correspondent;
    if (correspondent != null) expect(await client.correspondentName(correspondent), isNotEmpty);
  }, skip: skip);
}
