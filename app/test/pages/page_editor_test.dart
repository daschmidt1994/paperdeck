import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/features/pages/page_actions.dart';
import 'package:paperdeck/features/pages/page_editor_screen.dart';
import 'package:paperdeck/features/pages/page_support.dart';
import 'package:paperdeck/features/pages/pdf_page_source.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

class _Pages implements PdfPageSource {
  bool disposed = false;
  @override
  int get pageCount => 3;
  @override
  Widget page(BuildContext context, int number) => Text('render $number');
  @override
  Future<void> dispose() async => disposed = true;
}

class _Session extends SessionNotifier {
  _Session(this.client);
  final PaperlessClient client;
  @override
  Future<Session> build() async => Session(accounts: const [], client: client);
}

void main() {
  const doc = Document(id: 5, title: 'Contract', mimeType: 'application/pdf');
  late FakeAdapter adapter;
  late _Pages pages;
  late PaperlessClient client;
  var changed = 0;
  var deleted = 0;

  setUp(() {
    changed = 0;
    deleted = 0;
    pages = _Pages();
    adapter = FakeAdapter()
      ..on('POST', '/api/documents/edit_pdf/', (_) => FakeResponse(200, json: {'result': 'OK', 'task_id': 't1'}))
      ..on('POST', '/api/documents/reprocess/', (_) => FakeResponse(200, json: {'result': 'OK', 'task_id': 't2'}));
    client = PaperlessClient(baseUrl: 'https://paperless.example.com', token: '', dio: fakeDio(adapter));
  });

  void task(String id, String status, {String? result}) => adapter.on(
    'GET',
    '/api/tasks/',
    (_) => FakeResponse(
      200,
      json: {
        'count': 1,
        'results': [
          {'id': 1, 'task_id': id, 'status': status, 'result': result},
        ],
      },
    ),
  );

  Future<void> open(WidgetTester tester, Future<void> Function(BuildContext, WidgetRef) action) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => _Session(client)),
          clientProvider.overrideWithValue(client),
          pdfPageSourceProvider.overrideWithValue((_, _, _) async => pages),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(sessionProvider);
                return TextButton(onPressed: () => action(context, ref), child: const Text('go'));
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  Future<void> openEditor(WidgetTester tester) => open(
    tester,
    (context, ref) =>
        editDocumentPages(context, ref, doc, onChanged: () => changed++, onOriginalDeleted: () => deleted++),
  );

  Finder inPage(int page, String tooltip) =>
      find.descendant(of: find.byKey(ValueKey('page-$page')), matching: find.byTooltip(tooltip));

  Object? sent() => jsonDecode(adapter.requests.singleWhere((r) => r.method == 'POST').body!);

  bool saveEnabled(WidgetTester tester) =>
      tester.widget<TextButton>(find.widgetWithText(TextButton, 'Save')).onPressed != null;

  testWidgets('renders pages; save needs a change and at least one page', (tester) async {
    await openEditor(tester);
    expect(find.text('render 1'), findsOneWidget);
    expect(find.text('Page 3'), findsOneWidget);
    expect(saveEnabled(tester), isFalse);
    await tester.tap(inPage(1, 'Rotate right'));
    await tester.pump();
    expect(saveEnabled(tester), isTrue);
    for (var page = 1; page <= 3; page++) {
      await tester.ensureVisible(inPage(page, 'Delete'));
      await tester.tap(inPage(page, 'Delete'));
      await tester.pumpAndSettle();
    }
    expect(saveEnabled(tester), isFalse);
    expect(find.text('At least one page must remain.'), findsOneWidget);
    await tester.tap(inPage(3, 'Undo'));
    await tester.pump();
    expect(saveEnabled(tester), isTrue);
  });

  testWidgets('long-press drag reorders and replacing reports the task result', (tester) async {
    task('t1', 'SUCCESS');
    await openEditor(tester);
    final drag = await tester.startGesture(tester.getCenter(find.text('render 1')));
    await tester.pump(const Duration(seconds: 1));
    await drag.moveTo(tester.getCenter(find.byKey(const ValueKey('page-2'))));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('pages reordered'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(sent(), {
      'documents': [5],
      'operations': [
        for (final page in [2, 1, 3]) {'page': page, 'rotate': 0, 'doc': 0},
      ],
      'update_document': true,
      'delete_original': false,
      'include_metadata': true,
    });
    expect(find.byType(PageEditorScreen), findsNothing);
    expect(pages.disposed, isTrue);
    expect(find.text('Page changes queued'), findsOneWidget);
    expect(changed, 0, reason: 'nothing is confirmed yet');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(changed, 1);
    expect(find.text('The server has edited the document'), findsOneWidget);
    expect(deleted, 0);
  });

  testWidgets('split saves new documents and can delete the original; failures are shown', (tester) async {
    task('t1', 'FAILURE', result: 'broken page');
    await openEditor(tester);
    await tester.tap(inPage(1, 'Split after this page'));
    await tester.pump();
    expect(find.text('Page 2 · Doc 2'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Replace this document'), findsNothing);
    await tester.tap(find.text('Delete original'));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('split into 2 documents'), findsWidgets);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(sent(), containsPair('delete_original', true));
    expect(sent(), containsPair('update_document', false));
    expect(deleted, 1);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Processing failed: broken page'), findsOneWidget);
    expect(changed, 0);
  });

  testWidgets('reprocess asks first', (tester) async {
    task('t2', 'SUCCESS');
    await open(tester, (context, ref) => reprocessDocuments(context, ref, [5], onChanged: () => changed++));
    expect(find.text('Reprocess this document?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);

    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Reprocess'));
    await tester.pumpAndSettle();
    expect(sent(), {
      'documents': [5],
    });
    expect(find.text('Reprocessing queued'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(changed, 1);
    expect(find.text('Reprocessing finished'), findsOneWidget);
  });

  test('menu gating follows API and server version', () {
    expect(serverSupportsEditPdf(10, null), isTrue);
    expect(serverSupportsEditPdf(9, '2.18.0'), isTrue);
    expect(serverSupportsEditPdf(9, '2.17.1'), isFalse);
    expect(serverSupportsEditPdf(9, null), isFalse);
    expect(canEditPages(doc, apiVersion: 10), isTrue);
    const image = Document(id: 1, title: 'x', mimeType: 'image/jpeg', archivedFileName: 'x.pdf');
    expect(canEditPages(image, apiVersion: 10), isFalse);
    const readOnly = Document(id: 1, title: 'x', mimeType: 'application/pdf', userCanChange: false);
    expect(canEditPages(readOnly, apiVersion: 10), isFalse);
  });
}
