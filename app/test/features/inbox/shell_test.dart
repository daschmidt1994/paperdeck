import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/app/router.dart';
import 'package:paperdeck/app/shell.dart';
import 'package:paperdeck/core/data/document_filter.dart';
import 'package:paperdeck/features/inbox/inbox_screen.dart';
import 'package:paperdeck/features/labels/labels_screen.dart';

import '../../helpers/fake_adapter.dart';
import '../../helpers/tab_test_app.dart';

void main() {
  testWidgets('shell shows the inbox count, opens details and switches to filtered documents', (tester) async {
    final adapter = FakeAdapter();
    adapter.on(
      'GET',
      '/api/statistics/',
      (_) => FakeResponse(
        200,
        json: {
          'inbox_tags': [9],
          'documents_inbox': 1,
        },
      ),
    );
    adapter.on(
      'GET',
      '/api/documents/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {
              'id': 42,
              'title': 'Invoice',
              'tags': [9],
            },
          ],
        },
      ),
    );
    adapter.on(
      'GET',
      '/api/tags/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {'id': 9, 'name': 'New', 'is_inbox_tag': true, 'document_count': 1},
          ],
        },
      ),
    );
    for (final endpoint in ['correspondents', 'document_types', 'storage_paths', 'custom_fields']) {
      adapter.on('GET', '/api/$endpoint/', (_) => FakeResponse(200, json: {'results': []}));
    }

    final router = GoRouter(
      initialLocation: Routes.labels,
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => AppShell(shell: shell),
          branches: [
            for (final entry in {
              Routes.home: const Text('Home tab'),
              Routes.documents: const Text('Documents tab'),
              Routes.labels: const LabelsScreen(),
              Routes.inbox: const InboxScreen(),
            }.entries)
              StatefulShellBranch(
                routes: [GoRoute(path: entry.key, builder: (_, _) => entry.value)],
              ),
          ],
        ),
        GoRoute(path: '${Routes.documents}/:id', builder: (_, state) => Text('Detail ${state.pathParameters['id']}')),
      ],
    );
    addTearDown(router.dispose);
    final container = await pumpTab(tester, adapter, Router.withConfig(config: router));
    expect(find.descendant(of: find.byType(Badge), matching: find.text('1')), findsWidgets);
    await tester.tap(find.byIcon(Icons.filter_list));
    await tester.pumpAndSettle();
    expect(find.text('Documents tab'), findsOneWidget);
    expect(container.read(documentQueryProvider).tagIds, {9});
    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Invoice'));
    await tester.pumpAndSettle();
    expect(find.text('Detail 42'), findsOneWidget);
  });
}
