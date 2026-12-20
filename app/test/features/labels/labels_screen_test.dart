import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/api/document_query.dart';
import 'package:paperdeck/core/data/document_filter.dart';
import 'package:paperdeck/features/labels/labels_screen.dart';

import '../../helpers/fake_adapter.dart';
import '../../helpers/tab_test_app.dart';

void main() {
  late FakeAdapter adapter;
  setUp(() {
    adapter = FakeAdapter();
    adapter.on(
      'GET',
      '/api/tags/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {'id': 1, 'name': 'Archive', 'document_count': 1, 'user_can_change': false},
            {'id': 2, 'name': 'Work', 'document_count': 7, 'is_inbox_tag': true, 'parent': 1, 'color': '#ffffff'},
          ],
        },
      ),
    );
    adapter.on(
      'GET',
      '/api/correspondents/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {'id': 42, 'name': 'Alice', 'document_count': 12},
          ],
        },
      ),
    );
  });

  testWidgets('sorts, searches, respects permissions and filters while keeping the document sort', (tester) async {
    final container = await pumpTab(tester, adapter, const LabelsScreen());
    expect(find.text('1 document'), findsOneWidget);
    expect(find.byTooltip('Inbox tag'), findsOneWidget);
    expect(find.byIcon(Icons.edit), findsOneWidget);
    expect(find.byIcon(Icons.delete), findsOneWidget);
    expect(tester.getTopLeft(find.text('Work')).dy, lessThan(tester.getTopLeft(find.text('Archive')).dy));
    await tester.tap(find.byTooltip('Sort by'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Work')).dy, greaterThan(tester.getTopLeft(find.text('Archive')).dy));
    await tester.enterText(find.byType(TextField), 'wOr');
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsNothing);
    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pumpAndSettle();
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('12 documents'), findsOneWidget);
    container
        .read(documentQueryProvider.notifier)
        .set(const DocumentQuery(tagIds: {2}, text: 'old', sortField: SortField.title, sortReverse: false));
    await tester.tap(find.byIcon(Icons.filter_list));
    expect(container.read(documentQueryProvider).toQueryParameters(), {
      'correspondent__id__in': '42',
      'ordering': 'title',
    });
  });

  testWidgets('edit can clear the parent and shows server name errors in place', (tester) async {
    adapter.on(
      'PATCH',
      '/api/tags/2/',
      (_) => FakeResponse(
        400,
        json: {
          'name': ['Already taken'],
        },
      ),
    );
    await pumpTab(tester, adapter, const LabelsScreen());
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('No parent').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Other');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Already taken'), findsOneWidget);
    expect(find.text('Edit tag'), findsOneWidget);
    expect(jsonDecode(adapter.requests.last.body!), {
      'name': 'Other',
      'match': '',
      'matching_algorithm': 6,
      'is_insensitive': true,
      'color': '#ffffff',
      'is_inbox_tag': true,
      'parent': null,
    });
  });

  testWidgets('select editor removes, renames and adds options without reassigning IDs', (tester) async {
    adapter.on(
      'GET',
      '/api/custom_fields/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {
              'id': 9,
              'name': 'Status',
              'data_type': 'select',
              'document_count': 4,
              'extra_data': {
                'select_options': [
                  {'id': 'one', 'label': 'Open'},
                  {'id': 'two', 'label': 'Paid'},
                ],
              },
            },
          ],
        },
      ),
    );
    adapter.on('PATCH', '/api/custom_fields/9/', (_) => FakeResponse(200, json: {'id': 9}));
    await pumpTab(tester, adapter, const LabelsScreen(), locale: 'de');
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    expect(find.text('Auswahl · 4 Dokumente'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.remove_circle_outline).first);
    await tester.pumpAndSettle();
    expect(find.text('Paid'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, 'Settled');
    await tester.tap(find.text('Option hinzufügen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, 'Late');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final patch = adapter.requests.singleWhere((r) => r.method == 'PATCH');
    expect(jsonDecode(patch.body!), {
      'name': 'Status',
      'extra_data': {
        'select_options': [
          {'id': 'two', 'label': 'Settled'},
          {'label': 'Late'},
        ],
      },
    });
    expect(adapter.requests.where((r) => r.path == '/api/custom_fields/'), hasLength(2));
  });

  testWidgets('tests a storage path against the entered document before saving', (tester) async {
    adapter.on('GET', '/api/storage_paths/', (_) => FakeResponse(200, json: {'results': []}));
    adapter.on('POST', '/api/storage_paths/test/', (_) => FakeResponse(200, json: 'Invoice.pdf'));
    await pumpTab(tester, adapter, const LabelsScreen());
    await tester.tap(find.byIcon(Icons.folder_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a positive document ID.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(1), '{{ title }}');
    await tester.enterText(find.byType(TextFormField).at(2), '31');
    await tester.tap(find.text('Test'));
    await tester.pumpAndSettle();
    expect(find.text('Invoice.pdf'), findsOneWidget);
    expect(jsonDecode(adapter.requests.last.body!), {'document': 31, 'path': '{{ title }}'});
  });
}
