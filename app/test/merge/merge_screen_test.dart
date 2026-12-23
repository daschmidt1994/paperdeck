import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/features/merge/merge_screen.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

void main() {
  const account = ServerAccount(id: 'a', baseUrl: 'https://example.com', username: 'test');
  late FakeAdapter adapter;
  Future<void> open(WidgetTester tester, {bool editable = true}) async {
    adapter = FakeAdapter();
    final client = PaperlessClient(baseUrl: account.baseUrl, token: '', dio: fakeDio(adapter));
    adapter.on('POST', '/api/documents/merge/', (_) => FakeResponse(200, json: {'task_id': 'job'}));
    adapter.on(
      'GET',
      '/api/tasks/',
      (_) => FakeResponse(
        200,
        json: [
          {'task_id': 'other', 'status': 'SUCCESS'},
          {
            'task_id': 'job',
            'status': 'FAILURE',
            'result_data': {'error_message': 'Cannot merge'},
          },
        ],
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [clientProvider.overrideWithValue(client), activeAccountProvider.overrideWithValue(account)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  final queued = await Navigator.push<QueuedMerge>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MergeScreen(
                        documents: [
                          const Document(id: 1, title: 'First'),
                          Document(id: 2, title: 'Second', userCanChange: editable),
                        ],
                      ),
                    ),
                  );
                  if (context.mounted && queued != null) await trackMerge(context, ref, client, queued.taskId);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.merge));
    await tester.pumpAndSettle();
  }

  testWidgets('reorder keeps metadata tied to the chosen document and polls the queued job', (tester) async {
    await open(tester);
    expect(tester.widget<RadioGroup<int?>>(find.byType(RadioGroup<int?>)).groupValue, 1);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_handle).first));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 9));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    await drag.up();
    await tester.pumpAndSettle();
    await submit(tester);
    expect(jsonDecode(adapter.requests.first.body!), {
      'documents': [2, 1],
      'metadata_document_id': 2,
      'delete_originals': false,
    });
    expect(find.text('Merge queued'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.query['task_id'], 'job');
    expect(find.text('Cannot merge'), findsOneWidget);
  });

  testWidgets('deleting originals needs a second confirmation and supports no metadata', (tester) async {
    await open(tester);
    await tester.tap(find.text('None'));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await submit(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    await submit(tester);
    await tester.tap(find.text('Merge and delete originals'));
    await tester.pumpAndSettle();
    expect(jsonDecode(adapter.requests.first.body!), {
      'documents': [1, 2],
      'metadata_document_id': null,
      'delete_originals': true,
    });
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  });

  testWidgets('one read-only source excludes deleting originals', (tester) async {
    await open(tester, editable: false);
    expect(find.byType(Switch), findsNothing);
  });
}
