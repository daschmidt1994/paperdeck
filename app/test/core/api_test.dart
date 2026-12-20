import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/api_exception.dart';
import 'package:paperdeck/core/api/document_query.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';

import '../helpers/fake_adapter.dart';

void main() {
  group('normalizeBaseUrl', () {
    test('adds https and strips /api and slashes', () {
      expect(normalizeBaseUrl('paperless.example.com/'), 'https://paperless.example.com');
      expect(normalizeBaseUrl('https://x.example.com/api/'), 'https://x.example.com');
      expect(normalizeBaseUrl('http://10.0.0.5:8000'), 'http://10.0.0.5:8000');
      expect(normalizeBaseUrl('https://example.com/paperless/'), 'https://example.com/paperless');
    });

    test('rejects garbage', () {
      expect(normalizeBaseUrl(''), isNull);
      expect(normalizeBaseUrl('ftp://example.com'), isNull);
    });
  });

  group('DocumentQuery', () {
    test('maps filters to documented parameters', () {
      final q = DocumentQuery(
        text: 'invoice',
        tagIds: {1, 2},
        correspondentIds: {5},
        withoutDocumentType: true,
        inInbox: true,
        createdFrom: DateTime(2026, 1, 2),
        sortField: SortField.title,
        sortReverse: false,
      );
      final p = q.toQueryParameters();
      expect(p['title_content'], 'invoice');
      expect(p['tags__id__all'], '1,2');
      expect(p['correspondent__id__in'], '5');
      expect(p['document_type__isnull'], 1);
      expect(p['is_in_inbox'], 'true');
      expect(q.copyWith(inInbox: false).toQueryParameters()['is_in_inbox'], 'false');
      expect(p['created__date__gte'], '2026-01-02');
      expect(p['ordering'], 'title');
    });

    test('full text uses text on API 10 and query before', () {
      const q = DocumentQuery(text: 'rechnung', fullText: true);
      expect(q.toQueryParameters(apiVersion: 10)['text'], 'rechnung');
      expect(q.toQueryParameters(apiVersion: 7)['query'], 'rechnung');
    });

    test('saved view rules are translated', () {
      const view = SavedView(
        id: 1,
        name: 'Inbox',
        sortField: 'added',
        sortReverse: true,
        filterRules: [FilterRule(6, '155'), FilterRule(3, '4'), FilterRule(99, 'x')],
      );
      final unsupported = <int>[];
      final q = DocumentQuery.fromSavedView(view, unsupported: unsupported);
      expect(q.tagIds, {155});
      expect(q.correspondentIds, {4});
      expect(q.sortField, SortField.added);
      expect(unsupported, [99]);
    });
  });

  group('models', () {
    test('document parses API v10 shape', () {
      final d = Document.fromJson({
        'id': 7,
        'title': 'Strom',
        'correspondent': 3,
        'tags': [1, 2],
        'created': '2026-03-04',
        'added': '2026-03-05T10:00:00Z',
        'archived_file_name': 'x.pdf',
        'custom_fields': [
          {'field': 4, 'value': 'EUR12.50'},
        ],
        'notes': [
          {
            'id': 1,
            'note': 'n',
            'user': {'id': 2, 'username': 'max'},
          },
        ],
        '__search_hit__': {'score': 1.5, 'highlights': 'a <span>b</span>', 'rank': 0},
      });
      expect(d.created, DateTime(2026, 3, 4));
      expect(d.tags, [1, 2]);
      expect(d.hasArchive, isTrue);
      expect(d.customFields.single.value, 'EUR12.50');
      expect(d.notes.single.user, 'max');
      expect(d.searchHit?.score, 1.5);
      final round = Document.fromJson(d.toJson());
      expect(round.created, d.created);
      expect(round.title, 'Strom');
    });

    test('task parses v10 and v9', () {
      final v10 = PaperlessTask.fromJson({
        'id': 1,
        'task_id': 'abc',
        'status': 'success',
        'related_document_ids': [9],
        'input_data': {'filename': 'a.pdf'},
      });
      expect(v10.status, TaskStatus.success);
      expect(v10.relatedDocumentIds, [9]);
      expect(v10.fileName, 'a.pdf');
      final failed = PaperlessTask.fromJson({
        'status': 'failure',
        'task_type_display': 'Consume File',
        'result_data': {'error_message': 'Unsupported file', 'traceback': 'internal'},
      });
      expect(failed.typeDisplay, 'Consume File');
      expect(failed.result, 'Unsupported file');
      final v9 = PaperlessTask.fromJson({'id': 2, 'task_id': 'x', 'status': 'FAILURE', 'related_document': '3'});
      expect(v9.status, TaskStatus.failure);
      expect(v9.relatedDocumentIds, [3]);
    });

    test('select options in both formats', () {
      final modern = CustomField.fromJson({
        'id': 1,
        'name': 's',
        'data_type': 'select',
        'extra_data': {
          'select_options': [
            {'id': 'aa', 'label': 'A'},
          ],
        },
      });
      expect(modern.selectOptions.single.id, 'aa');
      final legacy = CustomField.fromJson({
        'id': 1,
        'name': 's',
        'data_type': 'select',
        'extra_data': {
          'select_options': ['A', 'B'],
        },
      });
      expect(legacy.selectOptions.last.id, '1');
    });
  });

  group('PaperlessClient', () {
    test('sends token and version header, parses documents', () async {
      final fake = FakeAdapter()
        ..on(
          'GET',
          '/api/documents/',
          (r) => FakeResponse(
            200,
            json: {
              'count': 1,
              'next': null,
              'results': [
                {'id': 1, 'title': 'A', 'tags': []},
              ],
            },
          ),
        );
      final client = PaperlessClient(
        baseUrl: 'https://paperless.example.com',
        token: 'secret',
        apiVersion: 9,
        dio: fakeDio(fake),
      );
      final page = await client.documents(const DocumentQuery(tagIds: {3}));
      expect(page.results.single.title, 'A');
      final req = fake.requests.single;
      expect(req.options.headers['Authorization'], 'Token secret');
      expect(req.options.headers['Accept'], 'application/json; version=9');
      expect(req.query['tags__id__all'], '3');
      expect(req.query['page'], '1');
    });

    test('list summaries omit OCR and retain the fields for sharing originals', () async {
      final fake = FakeAdapter()..on('GET', '/api/documents/', (_) => FakeResponse(200, json: {'results': []}));
      final client = PaperlessClient(baseUrl: 'https://paperless.example.com', token: '', dio: fakeDio(fake));
      await client.documents(DocumentQuery.empty, summaryOnly: true);
      final query = fake.requests.single.query;
      final fields = (query['fields'] as String).split(',');
      expect(fields, containsAll(['id', 'title', 'tags', 'original_file_name', 'archived_file_name', 'mime_type']));
      expect(fields, isNot(contains('content')));
      expect(query.containsKey('truncate_content'), isFalse);
    });

    test('offline metadata requests ordered fields and rejects ambiguous empty listings', () async {
      final fake = FakeAdapter();
      final client = PaperlessClient(baseUrl: '', token: '', dio: fakeDio(fake));
      fake.on('GET', '/api/documents/', (_) => FakeResponse(200, json: {'count': 0, 'results': []}));
      expect((await client.offlineMetadata(page: 1)).results, isEmpty);
      final query = fake.requests.single.query;
      expect(query['ordering'], 'id');
      expect(query['fields'].split(','), containsAll(['id', 'modified', 'title']));
      expect(query['fields'].split(','), isNot(contains('content')));
      for (final body in [
        {},
        {'results': []},
        {'count': 0},
        {
          'count': 0,
          'results': [null],
        },
      ]) {
        fake.on('GET', '/api/documents/', (_) => FakeResponse(200, json: body));
        await expectLater(client.offlineMetadata(page: 1), throwsA(isA<ApiException>()));
      }
    });

    test('maps HTTP errors to ApiException kinds', () async {
      final fake = FakeAdapter()
        ..on('GET', '/api/statistics/', (r) => FakeResponse(401, json: {'detail': 'Invalid token.'}))
        ..on('PATCH', '/api/documents/1/', (r) => FakeResponse(400, json: {'title': ['This field may not be blank.']}));
      final client = PaperlessClient(baseUrl: 'https://p.example.com', token: 't', dio: fakeDio(fake));
      await expectLater(
        client.statistics(),
        throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiErrorKind.unauthorized)),
      );
      await expectLater(
        client.updateDocument(1, {'title': ''}),
        throwsA(
          isA<ApiException>()
              .having((e) => e.kind, 'kind', ApiErrorKind.validation)
              .having((e) => e.firstMessage, 'msg', 'title: This field may not be blank.'),
        ),
      );
    });

    test('labels follow pagination', () async {
      final fake = FakeAdapter()
        ..on('GET', '/api/tags/', (r) {
          final page = int.parse(r.query['page']!);
          return FakeResponse(
            200,
            json: {
              'count': 2,
              'next': page == 1 ? 'https://p.example.com/api/tags/?page=2' : null,
              'results': [
                {'id': page, 'name': 'T$page', 'color': '#ff0000', 'is_inbox_tag': page == 2},
              ],
            },
          );
        });
      final client = PaperlessClient(baseUrl: 'https://p.example.com', token: 't', dio: fakeDio(fake));
      final tags = await client.labels(LabelKind.tag);
      expect(tags.map((t) => t.name), ['T1', 'T2']);
      expect(tags.last.isInboxTag, isTrue);
    });

    test('upload sends multipart fields and returns task id', () async {
      final fake = FakeAdapter()..on('POST', '/api/documents/post_document/', (r) => FakeResponse(200, json: 'uuid-1'));
      final client = PaperlessClient(baseUrl: 'https://p.example.com', token: 't', dio: fakeDio(fake));
      final id = await client.uploadDocument(
        bytes: [1, 2, 3],
        fileName: 'scan.pdf',
        title: ' Scan ',
        created: DateTime(2026, 5, 6),
        correspondent: 7,
        documentType: 8,
        storagePath: 9,
        archiveSerialNumber: 10,
        tags: [1, 2],
        customFields: {
          4: 'x',
          5: false,
          6: [1, 2],
        },
      );
      expect(id, 'uuid-1');
      final body = fake.requests.single.body!;
      expect(body, contains('name="document"; filename="scan.pdf"'));
      expect(RegExp('name="tags"').allMatches(body).length, 2);
      for (final field in {
        'custom_fields': '{"4":"x","5":false,"6":[1,2]}',
        'title': 'Scan',
        'created': '2026-05-06T00:00:00',
        'correspondent': '7',
        'document_type': '8',
        'storage_path': '9',
        'archive_serial_number': '10',
      }.entries) {
        expect(body, contains('name="${field.key}"\r\n\r\n${field.value}\r\n'));
      }
    });

    test('tasks keep filters across pages and acknowledge by database ID', () async {
      final fake = FakeAdapter()
        ..on('GET', '/api/tasks/', (r) {
          final first = !r.query.containsKey('page');
          return FakeResponse(
            200,
            json: {
              'next': first ? '/api/tasks/?page=2' : null,
              'results': [
                {
                  'id': first ? 1 : 2,
                  'task_id': 'uuid',
                  'status': 'success',
                  'related_document_ids': [42],
                },
              ],
            },
          );
        })
        ..on('POST', '/api/tasks/acknowledge/', (r) => FakeResponse(200, json: {'result': 2}));
      final client = PaperlessClient(baseUrl: 'https://p.example.com', token: 't', dio: fakeDio(fake));
      final tasks = await client.tasks(taskId: 'uuid', acknowledged: false);
      expect(tasks.single.relatedDocumentIds, [42]);
      expect(fake.requests.single.query, {'task_id': 'uuid', 'acknowledged': 'false'});
      final page = await client.taskPage(
        page: 2,
        pageSize: 50,
        acknowledged: false,
        statuses: [TaskStatus.failure, TaskStatus.revoked],
      );
      expect(fake.requests.last.options.uri.queryParametersAll, {
        'page': ['2'],
        'page_size': ['50'],
        'status': ['failure', 'revoked'],
        'acknowledged': ['false'],
      });
      expect(page.hasMore, isFalse);
      await client.acknowledgeTasks([...tasks, ...page.results].map((t) => t.id).toList());
      expect(fake.requests.last.body, '{"tasks":[1,2]}');
    });
  });
}
