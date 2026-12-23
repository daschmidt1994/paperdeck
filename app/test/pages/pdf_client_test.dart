import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/pdf_operations.dart';

import '../helpers/fake_adapter.dart';

void main() {
  late FakeAdapter adapter;
  PaperlessClient client(int version) => PaperlessClient(
    baseUrl: 'https://paperless.example.com',
    token: '',
    apiVersion: version,
    dio: fakeDio(adapter),
  );
  const operations = [PdfPageOperation(page: 2, rotate: 90), PdfPageOperation(page: 1, doc: 1)];
  const operationJson = [
    {'page': 2, 'rotate': 90, 'doc': 0},
    {'page': 1, 'rotate': 0, 'doc': 1},
  ];

  setUp(() {
    adapter = FakeAdapter()
      ..on('POST', '/api/documents/edit_pdf/', (_) => FakeResponse(200, json: {'result': 'OK', 'task_id': 't1'}))
      ..on('POST', '/api/documents/reprocess/', (_) => FakeResponse(200, json: {'result': 'OK', 'task_id': 't2'}))
      ..on('POST', '/api/documents/bulk_edit/', (_) => FakeResponse(200, json: {'result': 'OK'}));
  });

  Object? sent() => jsonDecode(adapter.requests.single.body!);

  test('edit_pdf uses the dedicated endpoint on API 10', () async {
    expect(await client(10).editPdf(5, operations, deleteOriginal: true, includeMetadata: false), 't1');
    expect(adapter.requests.single.path, '/api/documents/edit_pdf/');
    expect(sent(), {
      'documents': [5],
      'operations': operationJson,
      'update_document': false,
      'delete_original': true,
      'include_metadata': false,
    });
  });

  test('edit_pdf uses bulk_edit on API 9', () async {
    expect(await client(9).editPdf(5, operations, updateDocument: true), isNull);
    expect(adapter.requests.single.path, '/api/documents/bulk_edit/');
    expect(sent(), {
      'documents': [5],
      'method': 'edit_pdf',
      'parameters': {
        'operations': operationJson,
        'update_document': true,
        'delete_original': false,
        'include_metadata': true,
      },
    });
  });

  test('reprocess on API 10', () async {
    expect(await client(10).reprocess([1, 2]), 't2');
    expect(adapter.requests.single.path, '/api/documents/reprocess/');
    expect(sent(), {
      'documents': [1, 2],
    });
  });

  test('reprocess on an old server', () async {
    expect(await client(3).reprocess([1]), isNull);
    expect(sent(), {
      'documents': [1],
      'method': 'reprocess',
      'parameters': <String, dynamic>{},
    });
  });
}
