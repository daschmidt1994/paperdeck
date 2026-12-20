import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/widgets/common.dart';
import 'package:paperdeck/core/widgets/document_card.dart';
import 'package:paperdeck/features/inbox/inbox_screen.dart';

import '../../helpers/fake_adapter.dart';
import '../../helpers/tab_test_app.dart';

void main() {
  late FakeAdapter adapter;
  late bool done;
  const invoice = {
    'id': 17,
    'title': 'Invoice',
    'tags': [1, 5, 6],
  };
  setUp(() {
    done = false;
    adapter = FakeAdapter();
    adapter.on(
      'GET',
      '/api/statistics/',
      (_) => FakeResponse(
        200,
        json: {
          'inbox_tags': [5, 6, 8],
          'documents_inbox': done ? 0 : 1,
        },
      ),
    );
    adapter.on(
      'GET',
      '/api/documents/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [if (!done) invoice],
        },
      ),
    );
    for (final endpoint in ['tags', 'correspondents', 'document_types', 'storage_paths', 'custom_fields']) {
      adapter.on('GET', '/api/$endpoint/', (_) => FakeResponse(200, json: {'results': []}));
    }
    adapter.on('POST', '/api/documents/bulk_edit/', (request) {
      done = (jsonDecode(request.body!)['parameters']['remove_tags'] as List).isNotEmpty;
      return FakeResponse(200, json: {'result': 'OK'});
    });
  });
  List<dynamic> edits() => [
    for (final request in adapter.requests)
      if (request.path == '/api/documents/bulk_edit/') jsonDecode(request.body!),
  ];
  Future<void> swipe(WidgetTester tester, double distance) async {
    await tester.drag(find.byType(DocumentCard).first, Offset(distance, 0));
    await tester.pumpAndSettle();
  }

  testWidgets('empty state and pull to refresh use the newest-first inbox filter', (tester) async {
    done = true;
    await pumpTab(tester, adapter, const InboxScreen(), locale: 'de');
    expect(find.text('Alles erledigt'), findsOneWidget);
    expect(find.byIcon(Icons.folder_outlined), findsOneWidget);
    final request = adapter.requests.singleWhere((r) => r.path == '/api/documents/');
    expect(request.query['ordering'], '-added');
    expect(request.query['is_in_inbox'], 'true');
    done = false;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 350));
    await tester.pumpAndSettle();
    expect(find.text('Invoice'), findsOneWidget);
  });

  testWidgets('missing inbox configuration explains where to set it up', (tester) async {
    adapter.on('GET', '/api/statistics/', (_) => FakeResponse(200, json: {'inbox_tags': []}));
    await pumpTab(tester, adapter, const InboxScreen());
    expect(find.text('No inbox tag'), findsOneWidget);
    expect(find.text('All done'), findsNothing);
    expect(find.byType(DocumentCard), findsNothing);
    expect(adapter.requests.where((r) => r.path == '/api/documents/'), isEmpty);
  });

  testWidgets('swipe right removes only assigned inbox tags and Undo adds those tags back', (tester) async {
    await pumpTab(tester, adapter, const InboxScreen());
    await swipe(tester, 300);
    expect(edits().single, {
      'method': 'modify_tags',
      'documents': [17],
      'parameters': {
        'remove_tags': [5, 6],
        'add_tags': [],
      },
    });
    expect(find.text('All done'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(edits().last, {
      'method': 'modify_tags',
      'documents': [17],
      'parameters': {
        'add_tags': [5, 6],
        'remove_tags': [],
      },
    });
    expect(find.text('Invoice'), findsOneWidget);
  });

  testWidgets('waits for the matching queued bulk task before offering Undo', (tester) async {
    adapter.on('POST', '/api/documents/bulk_edit/', (_) => FakeResponse(200, json: {'result': 'OK', 'task_id': 'job'}));
    var polls = 0;
    adapter.on('GET', '/api/tasks/', (r) {
      done = ++polls == 2;
      return FakeResponse(
        200,
        json: {
          'results': [
            {'task_id': 'other', 'status': 'failure'},
            {'task_id': 'job', 'status': done ? 'success' : 'started'},
          ],
        },
      );
    });
    await pumpTab(tester, adapter, const InboxScreen());
    await swipe(tester, 300);
    expect(polls, 2);
    expect(find.text('All done'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
  });

  testWidgets('mark all without a complete ID list uses only the inbox filter', (tester) async {
    await pumpTab(tester, adapter, const InboxScreen());
    await tester.tap(find.text('Mark all as done'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Mark all as done'));
    await tester.pumpAndSettle();
    expect(edits().single, {
      'all': true,
      'filters': {'is_in_inbox': 'true'},
      'method': 'modify_tags',
      'parameters': {
        'add_tags': [],
        'remove_tags': [5, 6, 8],
      },
    });
    expect(find.text('All done'), findsOneWidget);
  });

  testWidgets('failed swipe leaves the card visible and reports the error', (tester) async {
    adapter.on('POST', '/api/documents/bulk_edit/', (_) => FakeResponse(403));
    await pumpTab(tester, adapter, const InboxScreen());
    await swipe(tester, 300);
    expect(find.text('Invoice'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    expect(find.text('You do not have permission for this action.'), findsOneWidget);
  });

  testWidgets('swipe left only deletes after confirmation', (tester) async {
    adapter.on('DELETE', '/api/documents/17/', (_) {
      done = true;
      return FakeResponse(204);
    });
    await pumpTab(tester, adapter, const InboxScreen());
    await swipe(tester, -300);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(done, isFalse);
    await swipe(tester, -300);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(find.text('All done'), findsOneWidget);
  });

  testWidgets('loads another page and confirms all IDs including unloaded documents', (tester) async {
    adapter.on(
      'GET',
      '/api/documents/',
      (r) => FakeResponse(
        200,
        json: done
            ? {'results': []}
            : {
                'count': 3,
                'all': [17, 18, 19],
                'next': 'next',
                'results': [
                  if (r.query['page'] == '1')
                    invoice
                  else
                    {
                      'id': 18,
                      'title': 'Contract',
                      'tags': [8],
                    },
                ],
              },
      ),
    );
    await pumpTab(tester, adapter, const InboxScreen());
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('Contract'), findsOneWidget);
    await tester.tap(find.text('Mark all as done'));
    await tester.pumpAndSettle();
    expect(edits(), isEmpty);
    expect(find.textContaining('all 3 documents'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Mark all as done'));
    await tester.pumpAndSettle();
    expect(edits().single, {
      'method': 'modify_tags',
      'documents': [17, 18, 19],
      'parameters': {
        'add_tags': [],
        'remove_tags': [5, 6, 8],
      },
    });
    expect(find.text('All done'), findsOneWidget);
  });

  testWidgets('network fallback shows a read-only cached page', (tester) async {
    await pumpTab(tester, adapter, const InboxScreen());
    adapter.on('GET', '/api/documents/', (_) => throw const SocketException('offline'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 350));
    await tester.pumpAndSettle();
    expect(find.byType(OfflineBanner), findsOneWidget);
    expect(find.text('Invoice'), findsOneWidget);
    expect(find.byType(Dismissible), findsNothing);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Mark all as done')).enabled, isFalse);
  });
}
