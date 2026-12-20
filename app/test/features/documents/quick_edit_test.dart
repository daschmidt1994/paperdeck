import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/widgets/document_card.dart';
import 'package:paperdeck/features/documents/quick_edit_sheet.dart';

import '../../helpers/fake_adapter.dart';
import '../../helpers/tab_test_app.dart';

void main() {
  late FakeAdapter adapter;
  late Map<String, dynamic> server;
  Document? result;

  setUp(() {
    result = null;
    server = {
      'id': 7,
      'title': 'A1 Rechnung',
      'tags': [1],
      'correspondent': null,
      'document_type': null,
    };
    adapter = FakeAdapter();
    adapter.on(
      'GET',
      '/api/tags/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {'id': 1, 'name': 'Eingang', 'color': '#e8590c', 'is_inbox_tag': true, 'document_count': 12},
            {'id': 2, 'name': 'Abo', 'color': '#a6cee3', 'document_count': 40},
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
            {'id': 3, 'name': 'A1', 'document_count': 9},
          ],
        },
      ),
    );
    for (final endpoint in ['document_types', 'storage_paths', 'custom_fields']) {
      adapter.on('GET', '/api/$endpoint/', (_) => FakeResponse(200, json: {'results': []}));
    }
    adapter.on('PATCH', '/api/documents/7/', (request) {
      server = {...server, ...jsonDecode(request.body!) as Map<String, dynamic>};
      return FakeResponse(200, json: server);
    });
    adapter.on('POST', '/api/tags/', (request) {
      final body = jsonDecode(request.body!) as Map<String, dynamic>;
      return FakeResponse(201, json: {'id': 9, 'name': body['name'], 'color': body['color']});
    });
  });

  List<Map<String, dynamic>> patches() => [
    for (final r in adapter.requests)
      if (r.method == 'PATCH') jsonDecode(r.body!) as Map<String, dynamic>,
  ];

  Future<void> open(WidgetTester tester) async {
    await pumpTab(
      tester,
      adapter,
      Builder(
        builder: (context) => Center(
          child: FilledButton(
            onPressed: () async => result = await showQuickEdit(context, Document.fromJson(server)),
            child: const Text('open'),
          ),
        ),
      ),
      locale: 'de',
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('each tap saves immediately: toggle tags and pick a correspondent', (tester) async {
    await open(tester);
    expect(find.text('Schnell bearbeiten'), findsOneWidget);
    await tester.tap(find.text('Eingang'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A1'));
    await tester.pumpAndSettle();
    expect(patches(), [
      {'tags': <dynamic>[]},
      {
        'tags': [2],
      },
      {'correspondent': 3},
    ]);
    await tester.tap(find.byTooltip('Schließen'));
    await tester.pumpAndSettle();
    expect(result?.tags, [2]);
    expect(result?.correspondent, 3);
  });

  testWidgets('search offers to create a missing tag and assigns it', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'Steuer');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tag „Steuer“ anlegen'));
    await tester.pumpAndSettle();
    expect(adapter.requests.where((r) => r.method == 'POST' && r.path == '/api/tags/'), hasLength(1));
    expect(patches().single, {
      'tags': [1, 9],
    });
  });

  testWidgets('a failed save restores the previous selection', (tester) async {
    adapter.on('PATCH', '/api/documents/7/', (_) => FakeResponse(403, json: {'detail': 'nope'}));
    await open(tester);
    await tester.tap(find.text('Abo'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsNWidgets(2)); // Eingang chip + close button
    expect(result, isNull);
  });

  testWidgets('the tag row of a card opens the quick editor', (tester) async {
    var opened = 0;
    await pumpTab(
      tester,
      adapter,
      DocumentCard(document: Document.fromJson(server), onTap: () {}, onQuickEdit: () => opened++),
    );
    await tester.tap(find.byIcon(Icons.edit_outlined));
    expect(opened, 1);
  });
}
