import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/features/settings/trash_screen.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

void main() {
  testWidgets('trash actions confirm, submit selected IDs and omit IDs only for empty all', (tester) async {
    final adapter = FakeAdapter();
    final client = PaperlessClient(baseUrl: '', token: '', dio: fakeDio(adapter));
    final ids = [8, 9, 10];
    adapter.on(
      'GET',
      '/api/trash/',
      (r) => FakeResponse(
        200,
        json: {
          'count': ids.length,
          'results': [
            for (final id in ids) {'id': id, 'title': 'Doc $id'},
          ],
        },
      ),
    );
    final bodies = <Map<String, dynamic>>[];
    adapter.on('POST', '/api/trash/', (r) {
      final body = jsonDecode(r.body!) as Map<String, dynamic>;
      bodies.add(body);
      ids.removeWhere((id) => body['documents'] == null || body['documents'].contains(id));
      return FakeResponse(
        200,
        json: {
          'result': 'OK',
          'doc_ids': body['documents'] ?? [10],
        },
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [clientProvider.overrideWithValue(client)],
        child: const MaterialApp(localizationsDelegates: [AppLocalizations.delegate], home: TrashScreen()),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('Empty trash'));
    await tap(find.text('Cancel'));
    expect(bodies, isEmpty);
    await tap(find.text('Doc 8'));
    await tap(find.byTooltip('Restore'));
    await tap(find.widgetWithText(FilledButton, 'Restore'));
    await tap(find.text('Doc 9'));
    await tap(find.byTooltip('Delete selected'));
    await tap(find.text('Delete'));
    await tap(find.byTooltip('Empty trash'));
    await tap(find.text('Delete'));
    expect(bodies, [
      {
        'action': 'restore',
        'documents': [8],
      },
      {
        'action': 'empty',
        'documents': [9],
      },
      {'action': 'empty'},
    ]);
    expect(find.text('Trash is empty'), findsOneWidget);
  });
}
