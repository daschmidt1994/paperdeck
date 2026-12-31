import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/app/router.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/document_query.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/sync/offline_storage.dart';
import 'package:paperdeck/core/widgets/common.dart';
import 'package:paperdeck/features/documents/document_detail_screen.dart';
import 'package:paperdeck/features/documents/document_files.dart';
import 'package:paperdeck/features/documents/documents_screen.dart';
import 'package:paperdeck/features/documents/edit_document_screen.dart';
import 'package:paperdeck/features/search/search_screen.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../helpers/fake_adapter.dart';

class _Session extends SessionNotifier {
  _Session(this.adapter);
  final FakeAdapter adapter;
  static const accounts = [
    ServerAccount(id: 'a', baseUrl: 'https://a.example', username: 'a'),
    ServerAccount(id: 'b', baseUrl: 'https://b.example', username: 'b'),
  ];
  Session make(ServerAccount a) => Session(
    accounts: accounts,
    active: a,
    client: PaperlessClient(
      baseUrl: a.baseUrl,
      token: '',
      dio: fakeDio(adapter, baseUrl: a.baseUrl),
    ),
  );
  @override
  Future<Session> build() async => make(accounts.first);
  @override
  Future<void> switchTo(String accountId) async {
    state = AsyncData(make(accounts.singleWhere((a) => a.id == accountId)));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late CacheDb db;
  late FakeAdapter adapter;
  late SharedPreferences prefs;
  late ProviderContainer container;
  late Directory offlineRoot;
  const path = '/api/documents/';
  const item = {'id': 1, 'title': 'Invoice'};
  Iterable<RecordedRequest> requests() => adapter.requests.where((r) => r.path == path);
  setUp(() async {
    // The shell's SyncScheduler would start a background sync against the fake server; these tests cover the
    // documents feature only.
    SharedPreferences.setMockInitialValues({'autoSyncOnStart': false});
    prefs = await SharedPreferences.getInstance();
    db = await CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
    offlineRoot = Directory.systemTemp.createTempSync('paperdeck-offline');
    adapter = FakeAdapter();
    for (final endpoint in ['correspondents', 'document_types', 'storage_paths', 'custom_fields']) {
      adapter.on('GET', '/api/$endpoint/', (_) => FakeResponse(200, json: {'results': []}));
    }
    adapter.on(
      'GET',
      '/api/tags/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {'id': 7, 'name': 'Finance', 'is_inbox_tag': true},
          ],
        },
      ),
    );
    adapter.on(
      'GET',
      path,
      (_) => FakeResponse(
        200,
        json: {
          'results': [item],
        },
      ),
    );
    adapter.on('GET', '${path}1/suggestions/', (_) => FakeResponse(200, json: {}));
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        cacheDbProvider.overrideWithValue(db),
        sessionProvider.overrideWith(() => _Session(adapter)),
        offlineRootProvider.overrideWithValue(() async => offlineRoot),
      ],
      // Shell providers (inbox badge, statistics) hit routes this fake does not serve; no retry timers in tests.
      retry: (_, _) => null,
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    offlineRoot.deleteSync(recursive: true);
  });

  Future<void> show(WidgetTester tester, Widget child) async {
    await container.read(sessionProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('debounces contains and resets a filtered empty list', (t) async {
    adapter.on(
      'GET',
      path,
      (r) => FakeResponse(
        200,
        json: {
          'results': r.query.containsKey('title_content') ? [] : [item],
        },
      ),
    );
    await show(t, const DocumentsScreen());
    expect(find.text('Invoice'), findsOneWidget);
    expect(requests().single.query['page_size'], '25');
    await t.enterText(find.byType(EditableText), 'draft');
    await t.pump(const Duration(milliseconds: 200));
    await t.enterText(find.byType(EditableText), 'report');
    await t.pump(const Duration(milliseconds: 200));
    expect(requests().length, 1);
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    expect(requests().last.query['title_content'], 'report');
    expect(find.text('No matching documents.'), findsOneWidget);
    await t.tap(find.text('Reset'));
    await t.pumpAndSettle();
    expect(find.text('Invoice'), findsOneWidget);
  });

  testWidgets('loads page two only on scroll and keeps page one cached', (t) async {
    adapter.on(
      'GET',
      path,
      (r) => FakeResponse(
        200,
        json: r.query['page'] == '1'
            ? {
                'results': List.generate(25, (i) => {'id': i, 'title': 'Row $i'}),
                'count': 26,
                'next': 'page2',
              }
            : {
                'results': [
                  {'id': 25, 'title': 'Last'},
                ],
                'count': 26,
              },
      ),
    );
    await show(t, const DocumentsScreen());
    expect(find.text('26 documents'), findsOneWidget);
    expect(requests().length, 1);
    for (int i = 0; i < 9 && find.text('Last').evaluate().isEmpty; i++) {
      await t.drag(find.byType(CustomScrollView), const Offset(0, -510));
      await t.pumpAndSettle();
    }
    expect(find.text('Last'), findsOneWidget);
    expect(requests().last.query['page'], '2');
    final cached = await db.get('a', 'docs.${DocumentQuery.empty.cacheKey}');
    expect((cached!.value as Map)['results'], hasLength(25));
  });

  testWidgets('network failure shows cached data but forbidden errors do not', (t) async {
    await db.put('a', 'docs.${DocumentQuery.empty.cacheKey}', {
      'results': [item],
    });
    adapter.on('GET', path, (_) => throw const SocketException('offline'));
    await show(t, const DocumentsScreen());
    expect(find.byType(OfflineBanner), findsOneWidget);
    expect(find.text('Invoice'), findsOneWidget);
    adapter.on('GET', path, (_) => FakeResponse(403, json: {}));
    await t.drag(find.byType(CustomScrollView), const Offset(0, 400));
    await t.pumpAndSettle();
    expect(find.byType(ErrorView), findsOneWidget);
    expect(find.text('Invoice'), findsNothing);
  });

  testWidgets('long press submits a tag id to bulk edit', (t) async {
    adapter.on('POST', '${path}bulk_edit/', (_) => FakeResponse(200, json: {'result': 'OK'}));
    await show(t, const DocumentsScreen());
    await t.longPress(find.text('Invoice'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Bulk actions'));
    await t.pumpAndSettle();
    await t.tap(find.text('Add tag'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Finance'));
    await t.pumpAndSettle();
    expect(jsonDecode(adapter.requests.singleWhere((r) => r.method == 'POST').body!), {
      'documents': [1],
      'method': 'add_tag',
      'parameters': {'tag': 7},
    });
    expect(find.byTooltip('Bulk actions'), findsNothing);
  });

  testWidgets('validates title and ASN then sends only changes and renders field errors', (t) async {
    adapter.on(
      'PATCH',
      '${path}1/',
      (_) => FakeResponse(
        400,
        json: {
          'archive_serial_number': ['Duplicate ASN'],
        },
      ),
    );
    await show(
      t,
      const EditDocumentScreen(
        document: Document(id: 1, title: 'Invoice', tags: [7], archiveSerialNumber: 2),
      ),
    );
    final fields = find.byType(TextFormField);
    await t.enterText(fields.first, ' ');
    await t.enterText(fields.last, '-3');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(find.textContaining('Enter a title'), findsOneWidget);
    expect(find.textContaining('whole number'), findsOneWidget);
    expect(adapter.requests.where((r) => r.method == 'PATCH'), isEmpty);
    await t.enterText(fields.first, 'Invoice');
    await t.enterText(fields.last, '7');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(jsonDecode(adapter.requests.singleWhere((r) => r.method == 'PATCH').body!), {'archive_serial_number': 7});
    expect(find.text('Duplicate ASN'), findsOneWidget);
  });

  testWidgets('full text, plain highlights, recent searches and title mode', (t) async {
    adapter.on(
      'GET',
      path,
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {
              ...item,
              '__search_hit__': {'highlights': '<b>Bill</b> &amp; tax'},
            },
          ],
        },
      ),
    );
    adapter.on('GET', '/api/search/autocomplete/', (_) => FakeResponse(200, json: ['Billing']));
    await show(t, const SearchScreen());
    await t.enterText(find.byType(EditableText), 'Bill');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(find.text('Billing'), findsOneWidget);
    expect(find.text('Bill & tax'), findsOneWidget);
    expect(requests().last.query['text'], 'Bill');
    await t.tap(find.text('Billing'));
    await t.pumpAndSettle();
    expect(prefs.getStringList('docs.recent.a'), ['Billing']);
    await t.tap(find.text('Title & content only'));
    await t.pumpAndSettle();
    expect(requests().last.query['title_content'], 'Billing');
    await t.tap(find.byTooltip('Clear'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Clear recent searches'));
    await t.pumpAndSettle();
    expect(prefs.containsKey('docs.recent.a'), isFalse);
  });

  testWidgets('deep link switches accounts before any document request', (t) async {
    adapter.on(
      'GET',
      '${path}1/',
      (_) => FakeResponse(200, json: {...item, 'mime_type': 'image/jpeg', 'content': 'Recognized'}),
    );
    await show(t, const DocumentDetailScreen(documentId: 1, accountId: 'b'));
    expect(find.text('Invoice'), findsOneWidget);
    expect(adapter.requests.map((r) => r.options.uri.host), everyElement('b.example'));
    await t.tap(find.text('OCR text'));
    await t.pumpAndSettle();
    expect(find.text('Recognized'), findsOneWidget);
  });

  testWidgets('a zoomed preview keeps horizontal drags instead of switching tabs', (t) async {
    // 1x1 transparent PNG.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );
    adapter.on('GET', '${path}1/', (_) => FakeResponse(200, json: {...item, 'mime_type': 'image/png'}));
    adapter.on('GET', '${path}1/preview/', (_) => FakeResponse(200, bytes: png));
    await show(t, const DocumentDetailScreen(documentId: 1));
    for (var i = 0; i < 50 && find.byType(InteractiveViewer).evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    ScrollPhysics? physics() => t.widget<TabBarView>(find.byType(TabBarView)).physics;
    final transform = t.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!;
    expect(physics(), isNull);
    transform.value = Matrix4.diagonal3Values(3, 3, 1);
    await t.pumpAndSettle();
    expect(physics(), isA<NeverScrollableScrollPhysics>());
    transform.value = Matrix4.identity();
    await t.pumpAndSettle();
    expect(physics(), isNull);

    // A second finger starts a pinch: the pager lets go so the preview can zoom. The preview has to fill the page,
    // as a real document does, or the pager is alone in the arena and takes the first finger right away.
    final large = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAyAAAAJYCAIAAAAVFBUnAAAIyklEQVR42u3WMQ0AAAzDsPIn3ZKYdtkQciUFAOBUJAAAMFgAAAYLAMBgAQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAAMFgAAAYLAMBgAQBgsAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQBgsAAAMFgAAAYLAMBgAQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAACDBQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAAMFgAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQBgsAAAMFgAAAYLAMBgAQBgsAAADBYAgMECAMBgAQAYLAAAgwUAYLAkAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAMBgAQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAACDBQCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAMFgAABgsAACDBQBgsAAAMFgAAAYLAMBgAQBgsAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAMBgAQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAAMFgAAAYLAMBgAQBgsAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQBgsCQAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAIDBAgAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAACDBQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAIA/A1jkT10lohZzAAAAAElFTkSuQmCC',
    );
    adapter.on('GET', '${path}1/preview/', (_) => FakeResponse(200, bytes: large));
    await show(t, const DocumentDetailScreen(documentId: 1, key: ValueKey('large')));
    bool small() =>
        find.byType(InteractiveViewer).evaluate().isEmpty || t.getSize(find.byType(InteractiveViewer)).width < 200;
    for (var i = 0; i < 100 && small(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(small(), isFalse);
    expect(physics(), isNull);
    final center = t.getCenter(find.byType(InteractiveViewer));
    final first = await t.startGesture(center - const Offset(30, 0), pointer: 7);
    await t.pump();
    await t.pump();
    expect(physics(), isNull);
    final second = await t.startGesture(center + const Offset(30, 0), pointer: 8);
    await t.pump();
    await t.pump();
    expect(physics(), isA<NeverScrollableScrollPhysics>());
    await second.up();
    await first.up();
    await t.pumpAndSettle();
    expect(physics(), isNull);
  });

  testWidgets('preview uses the active account offline copy and leaves it intact', (t) async {
    late DocumentFiles files;
    await show(
      t,
      Consumer(
        builder: (_, ref, _) {
          files = DocumentFiles(ref);
          return const SizedBox.shrink();
        },
      ),
    );
    final dir = Directory.systemTemp.createTempSync('paperdeck-test');
    try {
      final local = File('${dir.path}/offline.pdf')..writeAsStringSync('%PDF-');
      await db.putOffline('b', 1, local.path, 5, null);
      expect(await files.offline(1), isNull);
      await db.putOffline('a', 1, local.path, 5, null);
      const doc = Document(id: 1, title: 'Invoice', archivedFileName: 'doc.pdf');
      final preview = await t.runAsync(() => files.file(doc, forPreview: true));
      expect(preview?.path, local.path);
      await files.release();
      expect(local.existsSync(), isTrue);
      expect(adapter.requests, isEmpty);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('Keep offline downloads one document, marks it in the list and can be removed again', (t) async {
    adapter.on('GET', '${path}1/', (_) => FakeResponse(200, json: {...item, 'mime_type': 'image/jpeg'}));
    adapter.on('GET', '${path}1/download/', (_) => FakeResponse(200, bytes: utf8.encode('scan')));
    await show(t, const DocumentDetailScreen(documentId: 1));
    await t.tap(find.byIcon(Icons.more_vert));
    await t.pumpAndSettle();
    expect(find.text('Remove offline copy'), findsNothing);
    await t.tap(find.text('Keep offline'));
    OfflineDoc? copy;
    bool busy() => find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
    for (var i = 0; i < 100 && (copy == null || busy()); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
      copy = await t.runAsync<OfflineDoc?>(() => db.offline('a', 1));
    }
    await t.pump(const Duration(milliseconds: 100));
    expect(copy, isNotNull);
    expect(File(copy!.path).readAsStringSync(), 'scan');
    expect(container.read(appSettingsProvider).offlineEnabled, isTrue);

    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 300)); // offline ids reload, snack bar leaves
    }
    await t.tap(find.byIcon(Icons.more_vert));
    await t.pumpAndSettle();
    expect(find.text('Keep offline'), findsNothing);
    await t.tap(find.text('Remove offline copy'));
    for (var i = 0; i < 100 && (busy() || await t.runAsync(() => db.offline('a', 1)) != null); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    await t.pump(const Duration(milliseconds: 100));
    expect(await t.runAsync(() => db.offline('a', 1)), isNull);
    expect(File(copy.path).existsSync(), isFalse);
  });

  testWidgets('the document list marks documents kept offline', (t) async {
    final local = File('${offlineRoot.path}/1.pdf')..writeAsStringSync('%PDF-');
    await db.putOffline('a', 1, local.path, 5, null);
    await show(t, const DocumentsScreen());
    expect(find.text('Invoice'), findsOneWidget);
    expect(find.byIcon(Icons.offline_pin), findsOneWidget);
  });

  testWidgets('a switch never repeats the previous account search on the next server', (t) async {
    await prefs.setStringList('docs.recent.b', ['Second account']);
    await show(t, const SearchScreen());
    await t.enterText(find.byType(EditableText), 'Private');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(requests().single.query['text'], 'Private');
    await container.read(sessionProvider.notifier).switchTo('b');
    await t.pumpAndSettle();
    expect(find.text('Private'), findsNothing);
    expect(find.text('Second account'), findsOneWidget);
    expect(
      adapter.requests.where((r) => r.options.uri.host == 'b.example' && r.query.containsValue('Private')),
      isEmpty,
    );
  });

  testWidgets('account switch clears the documents tab search and selection', (t) async {
    await show(t, const DocumentsScreen());
    await t.enterText(find.byType(EditableText), 'Private');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.longPress(find.text('Invoice'));
    await t.pumpAndSettle();
    await container.read(sessionProvider.notifier).switchTo('b');
    await t.pumpAndSettle();
    expect(find.text('Private'), findsNothing);
    expect(find.byTooltip('Bulk actions'), findsNothing);
    expect(requests().last.options.uri.host, 'b.example');
    expect(requests().where((r) => r.options.uri.host == 'b.example' && r.query.containsValue('Private')), isEmpty);
  });

  testWidgets('tag picker applies only on confirmation and supports any, none and reset', (t) async {
    await show(t, const DocumentsScreen());
    await t.tap(find.text('Filter'));
    await t.pumpAndSettle();
    await t.tap(find.text('Tags'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(EditableText).last, 'fin');
    await t.pumpAndSettle();
    await t.tap(find.text('Finance'));
    await t.tap(find.text('Apply').last);
    await t.pumpAndSettle();
    await t.tap(find.text('At least one'));
    await t.tap(find.text('None').first);
    await t.pumpAndSettle();
    expect(requests().length, 1);
    await t.tap(find.text('Apply'));
    await t.pumpAndSettle();
    expect(requests().last.query['tags__id__in'], '7');
    expect(requests().last.query['correspondent__isnull'], '1');
    expect(find.text('Filter (2)'), findsOneWidget);
    await t.tap(find.text('Reset'));
    await t.pumpAndSettle();
    expect(requests().last.query.containsKey('tags__id__in'), isFalse);
  });

  testWidgets('persists grid mode, sort field and direction and opens saved views', (t) async {
    adapter.on(
      'GET',
      '/api/saved_views/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {
              'id': 4,
              'name': 'Unread',
              'sort_field': 'added',
              'filter_rules': [
                {'rule_type': 5, 'value': 'true'},
              ],
            },
          ],
        },
      ),
    );
    await show(t, const DocumentsScreen());
    for (final name in ['Detailed', 'Grid', 'Sort', 'Ascending', 'Title', 'Apply']) {
      await t.tap(find.text(name));
      await t.pumpAndSettle();
    }
    expect(prefs.getString('viewMode'), 'grid');
    expect(prefs.getString('sortField'), 'title');
    expect(prefs.getBool('sortReverse'), isFalse);
    expect(requests().last.query['ordering'], 'title');
    await t.tap(find.text('Saved views'));
    await t.pumpAndSettle();
    await t.tap(find.text('Unread'));
    await t.pumpAndSettle();
    expect(requests().last.query['is_in_inbox'], 'true');
    expect(requests().last.query['ordering'], 'added');
  });

  testWidgets('edit applies suggestions, next ASN, money and inbox removal in one patch', (t) async {
    await prefs.setBool('removeInboxTagsOnSave', true);
    adapter.on(
      'GET',
      '/api/custom_fields/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {'id': 2, 'name': 'Cost', 'data_type': 'monetary'},
          ],
        },
      ),
    );
    adapter.on(
      'GET',
      '/api/document_types/',
      (_) => FakeResponse(
        200,
        json: {
          'results': [
            {'id': 3, 'name': 'Bills'},
          ],
        },
      ),
    );
    adapter.on(
      'GET',
      '${path}1/suggestions/',
      (_) => FakeResponse(
        200,
        json: {
          'document_types': [3],
        },
      ),
    );
    adapter.on('GET', '${path}next_asn/', (_) => FakeResponse(200, json: 88));
    adapter.on('PATCH', '${path}1/', (_) => FakeResponse(200, json: item));
    await show(
      t,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push<Document>(
            context,
            MaterialPageRoute(
              builder: (_) => const EditDocumentScreen(
                document: Document(
                  id: 1,
                  title: 'Invoice',
                  tags: [7, 9],
                  customFields: [CustomFieldValue(field: 2, value: 'EUR1.00')],
                ),
              ),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await t.tap(find.text('Document type · Bills'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Next ASN'));
    await t.tap(find.text('Next ASN'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).last, '12,5');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(jsonDecode(adapter.requests.singleWhere((r) => r.method == 'PATCH').body!), {
      'archive_serial_number': 88,
      'document_type': 3,
      'tags': [9],
      'custom_fields': [
        {'field': 2, 'value': 'EUR12.50'},
      ],
    });
    expect(find.byType(EditDocumentScreen), findsNothing);
  });

  testWidgets('notes refresh after add and confirmed deletion', (t) async {
    const endpoint = '${path}1/notes/';
    final notes = <Map<String, dynamic>>[];
    adapter.on('GET', '${path}1/', (_) => FakeResponse(200, json: item));
    adapter.on('GET', endpoint, (_) => FakeResponse(200, json: notes));
    adapter.on('POST', endpoint, (r) {
      notes.add({'id': 23, 'note': jsonDecode(r.body!)['note']});
      return FakeResponse(200, json: notes);
    });
    adapter.on('DELETE', endpoint, (r) {
      notes.removeWhere((n) => n['id'].toString() == r.query['id']);
      return FakeResponse(200, json: notes);
    });
    await show(t, const DocumentDetailScreen(documentId: 1));
    await t.tap(find.text('Notes'));
    await t.pumpAndSettle();
    expect(find.text('No notes yet'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'Review invoice');
    await t.pump();
    await t.tap(find.byTooltip('Add note'));
    await t.pumpAndSettle();
    expect(find.text('Review invoice'), findsOneWidget);
    await t.tap(find.byTooltip('Delete'));
    await t.pumpAndSettle();
    expect(notes, hasLength(1));
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(find.text('No notes yet'), findsOneWidget);
    expect(notes, isEmpty);
  });

  testWidgets('phone layout keeps long ASNs legible and transitions from a card to detail', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    const data = {...item, 'created': '2026-10-28', 'archive_serial_number': 4294967295};
    adapter.on(
      'GET',
      path,
      (_) => FakeResponse(
        200,
        json: {
          'results': [data],
        },
      ),
    );
    adapter.on('GET', '${path}1/', (_) => FakeResponse(200, json: data));
    await container.read(sessionProvider.future);
    final router = container.read(routerProvider);
    addTearDown(router.dispose);
    router.go(Routes.documents);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('de'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('4294967295'), findsOneWidget);
    await t.tap(find.text('Invoice'));
    await t.pump();
    await t.pumpAndSettle();
    expect(find.text('Vorschau'), findsOneWidget);
    expect(find.byType(Hero), findsWidgets);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.text('4294967295'), findsOneWidget);
  });
}
