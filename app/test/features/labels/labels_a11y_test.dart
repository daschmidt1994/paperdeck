import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/labels/labels_screen.dart';

import '../../helpers/fake_adapter.dart';
import '../../helpers/tab_test_app.dart';

/// Label rows carry the only coloured, server-driven UI on this screen (tag avatar with the tag's colour plus a
/// coloured inbox icon). The guideline matchers keep it readable whatever colours the server sends.
void main() {
  testWidgets('the labels screen has labelled controls and readable contrast', (tester) async {
    final adapter = FakeAdapter()
      ..on(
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
      )
      ..on(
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
      )
      ..on('GET', '/api/document_types/', (_) => FakeResponse(200, json: {'results': []}))
      ..on('GET', '/api/storage_paths/', (_) => FakeResponse(200, json: {'results': []}))
      ..on('GET', '/api/custom_fields/', (_) => FakeResponse(200, json: {'results': []}));
    final handle = tester.ensureSemantics();
    await pumpTab(tester, adapter, const LabelsScreen());
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  });
}
