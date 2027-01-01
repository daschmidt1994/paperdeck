import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/app/app.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/data/repository.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/onboarding/login_screen.dart';
import 'package:paperdeck/features/pick/pick_bridge.dart';
import 'package:paperdeck/features/pick/picked_files.dart';
import 'package:paperdeck/features/upload/upload_controller.dart';
import 'package:paperdeck/features/upload/upload_queue.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/fake_adapter.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationCachePath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

class _Bridge implements PickBridge {
  final finished = <List<PickedFile>>[];
  var cancelled = 0;
  @override
  Future<PickRequest?> request() async => null;
  @override
  Future<void> finish(List<PickedFile> files) async => finished.add(files);
  @override
  Future<void> cancel() async => cancelled++;
}

class _Network extends Fake implements Connectivity {
  _Network(this.online);
  final bool online;
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => const Stream.empty();
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    online ? ConnectivityResult.wifi : ConnectivityResult.none,
  ];
}

class _Scanner implements CunningDocumentScannerPlatform {
  _Scanner(this.dir);
  final Directory dir;
  @override
  Future<ScanResult?> scanDocuments({
    required int noOfPages,
    required ScannerSource scannerSource,
    required ScanOutput output,
    required AndroidScannerMode androidScannerMode,
    IosScannerOptions? iosScannerOptions,
  }) async {
    final file = File('${dir.path}/page.png')..writeAsBytesSync(img.encodePng(img.Image(width: 50, height: 80)));
    return ScanResult(images: [file.path]);
  }

  @override
  Future<void> cleanCache() async {}
}

const _account = ServerAccount(id: 'test', baseUrl: 'https://paperless.example.com', username: 'test');

Map<String, dynamic> _doc(int id, String title, String mime) => {
  'id': id,
  'title': title,
  'mime_type': mime,
  'original_file_name': mime == 'image/jpeg' ? 'photo.jpeg' : 'scan.pdf',
  // The photo has an archived PDF, so its image is only reachable as the original.
  if (mime == 'image/jpeg') 'archived_file_name': 'photo.pdf',
  'tags': <int>[],
};

/// File and database work runs in real time: pump both until [done].
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(done(), isTrue, reason: 'condition not reached');
}

class _Harness {
  _Harness(this.dir, this.db, this.adapter, this.bridge);
  final Directory dir;
  final CacheDb db;
  final FakeAdapter adapter;
  final _Bridge bridge;

  UploadQueue get queue => UploadQueue(db, _account.id, () async => dir);

  Iterable<RecordedRequest> get downloads => adapter.requests.where((r) => r.path.endsWith('/download/'));
  Iterable<RecordedRequest> get uploads => adapter.requests.where((r) => r.path.endsWith('/post_document/'));
}

Future<_Harness> _start(
  WidgetTester tester, {
  PickRequest request = const PickRequest(),
  bool loggedIn = true,
  bool online = true,
  String locale = 'en',
  void Function(Directory dir)? prepare,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final dir = Directory.systemTemp.createTempSync('pick_test');
  prepare?.call(dir);
  final previousPaths = PathProviderPlatform.instance;
  PathProviderPlatform.instance = _Paths(dir.path);
  final db = (await tester.runAsync(() => CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate)))!;
  addTearDown(() async {
    PathProviderPlatform.instance = previousPaths;
    await tester.runAsync(db.close);
    dir.deleteSync(recursive: true);
  });
  final adapter = FakeAdapter()
    ..on(
      'GET',
      '/api/documents/',
      (_) => FakeResponse(
        200,
        json: {
          'count': 3,
          'results': [
            _doc(1, 'Invoice: March/2026', 'application/pdf'),
            _doc(2, 'Holiday photo', 'image/jpeg'),
            _doc(3, 'Receipt', 'application/pdf'),
          ],
        },
      ),
    )
    ..on('GET', '/api/documents/1/download/', (_) => FakeResponse(200, bytes: [1, 1, 1]))
    ..on('GET', '/api/documents/2/download/', (_) => FakeResponse(200, bytes: [2, 2]))
    ..on('GET', '/api/documents/3/download/', (_) => FakeResponse(200, bytes: [3]))
    ..on('POST', '/api/documents/post_document/', (_) => FakeResponse(200, json: 'task-1'));
  final dio = fakeDio(adapter);
  final client = PaperlessClient(baseUrl: dio.options.baseUrl, token: '', dio: dio);
  addTearDown(client.close);
  final bridge = _Bridge();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        cacheDbProvider.overrideWithValue(db),
        sessionProvider.overrideWithBuild(
          (_, _) =>
              loggedIn ? Session(accounts: [_account], active: _account, client: client) : const Session(accounts: []),
        ),
        appSettingsProvider.overrideWithBuild((_, _) => AppSettings(uploadOpenEditor: false, localeCode: locale)),
        connectivityProvider.overrideWithValue(_Network(online)),
        lookupProvider.overrideWith((_) async => const Lookup()),
        pickRequestProvider.overrideWithValue(request),
        pickBridgeProvider.overrideWithValue(bridge),
      ],
      child: const PaperdeckApp(),
    ),
  );
  final harness = _Harness(dir, db, adapter, bridge);
  if (loggedIn) await _until(tester, () => find.text('Receipt').evaluate().isNotEmpty);
  return harness;
}

void main() {
  sqfliteFfiInit();

  testWidgets('opens on the pick screen and returns the chosen document named after its title', (tester) async {
    final h = await _start(tester);
    expect(find.text('Choose document'), findsOneWidget);
    expect(find.text('Scan'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    await tester.tap(find.text('Invoice: March/2026'));
    await _until(tester, () => h.bridge.finished.isNotEmpty);
    final file = h.bridge.finished.single.single;
    expect(file.name, 'Invoice_ March_2026.pdf');
    expect(file.mimeType, 'application/pdf');
    expect(file.path, matches(RegExp('^${RegExp.escape(h.dir.path)}/picked/[0-9a-f-]{36}/Invoice_ March_2026.pdf\$')));
    expect(File(file.path).readAsBytesSync(), [1, 1, 1]);
    expect(h.downloads.single.query, isNot(contains('original')));
  });

  testWidgets('uses the offline copy without downloading and keeps it', (tester) async {
    final h = await _start(tester);
    final copy = File('${h.dir.path}/offline.pdf')..writeAsBytesSync([7, 7]);
    await tester.runAsync(() => h.db.putOffline(_account.id, 3, copy.path, 2, null));

    await tester.tap(find.text('Receipt'));
    await _until(tester, () => h.bridge.finished.isNotEmpty);
    expect(File(h.bridge.finished.single.single.path).readAsBytesSync(), [7, 7]);
    expect(copy.existsSync(), isTrue);
    expect(h.downloads, isEmpty);
  });

  testWidgets('greys out types the caller cannot read and hands over the original image', (tester) async {
    final h = await _start(tester, request: const PickRequest(mimeTypes: ['image/*']));
    expect(find.textContaining('Greyed-out'), findsOneWidget);

    await tester.tap(find.text('Receipt'), warnIfMissed: false);
    await tester.pump();
    await tester.tap(find.text('Holiday photo'));
    await _until(tester, () => h.bridge.finished.isNotEmpty);
    final file = h.bridge.finished.single.single;
    expect(file.name, 'Holiday photo.jpeg');
    expect(file.mimeType, 'image/jpeg');
    expect(h.downloads.single.path, '/api/documents/2/download/');
    expect(h.downloads.single.query['original'], 'true');
  });

  testWidgets('hands over several documents when the caller allows it', (tester) async {
    final h = await _start(tester, request: const PickRequest(allowMultiple: true));
    await tester.longPress(find.text('Invoice: March/2026'));
    await tester.pump();
    await tester.tap(find.text('Receipt'));
    await tester.pump();
    expect(h.bridge.finished, isEmpty);
    await tester.tap(find.text('Use 2'));
    await _until(tester, () => h.bridge.finished.isNotEmpty);
    expect(h.bridge.finished.single.map((f) => f.name), ['Invoice_ March_2026.pdf', 'Receipt.pdf']);
  });

  testWidgets('close cancels without a result', (tester) async {
    final h = await _start(tester, locale: 'de');
    expect(find.text('Dokument auswählen'), findsOneWidget);
    expect(find.text('Scannen'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(h.bridge.cancelled, 1);
    expect(h.bridge.finished, isEmpty);
  });

  Future<_Harness> scan(WidgetTester tester, {required bool online}) async {
    final original = CunningDocumentScannerPlatform.instance;
    final h = await _start(tester, online: online);
    CunningDocumentScannerPlatform.instance = _Scanner(h.dir);
    addTearDown(() => CunningDocumentScannerPlatform.instance = original);
    await tester.tap(find.text('Scan'));
    await _until(tester, () => find.text('Continue').evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Continue'));
    await _until(tester, () => h.bridge.finished.isNotEmpty);
    return h;
  }

  testWidgets('scan uploads to Paperless and returns the same PDF', (tester) async {
    final h = await scan(tester, online: true);
    final file = h.bridge.finished.single.single;
    expect(file.name, startsWith('Scan '));
    expect(file.name, endsWith('.pdf'));
    expect(file.mimeType, 'application/pdf');
    expect(String.fromCharCodes(File(file.path).readAsBytesSync().take(4)), '%PDF');
    expect(h.uploads, hasLength(1));
    expect(await tester.runAsync(h.queue.list), isEmpty);
  });

  testWidgets('offline scan stays in the upload queue and is still returned', (tester) async {
    final h = await scan(tester, online: false);
    final file = h.bridge.finished.single.single;
    expect(h.uploads, isEmpty);
    final queued = (await tester.runAsync(h.queue.list))!.single;
    expect(queued.pending, isTrue);
    expect(queued.name, file.name);
    final bytes = await tester.runAsync(h.queue.source(queued).read);
    expect(bytes, File(file.path).readAsBytesSync());
  });

  testWidgets('a scan from the pick screen is kept to be offered again', (tester) async {
    final first = await scan(tester, online: true);
    expect(first.bridge.finished.single.single.path, contains('/picked/$pickedScanPrefix'));
  });

  testWidgets('offers recent scans again and hands one over without scanning', (tester) async {
    late File earlier;
    final h = await _start(
      tester,
      prepare: (dir) {
        earlier = File('${dir.path}/picked/${pickedScanPrefix}1/Scan 2027-01-01.pdf')
          ..createSync(recursive: true)
          ..writeAsBytesSync([9, 9]);
        File('${dir.path}/picked/00000000-0000-0000-0000-000000000000/Invoice.pdf')
          ..createSync(recursive: true)
          ..writeAsBytesSync([1]);
      },
    );
    await _until(tester, () => find.text('Recently scanned here').evaluate().isNotEmpty);
    expect(find.text('Invoice.pdf'), findsNothing);
    await tester.tap(find.text('Scan 2027-01-01.pdf'));
    await _until(tester, () => h.bridge.finished.isNotEmpty);
    expect(h.bridge.finished.single.single.path, earlier.path);
    expect(h.uploads, isEmpty);
    expect(h.downloads, isEmpty);
  });

  testWidgets('recent scans of a type the caller cannot read are not offered', (tester) async {
    await _start(
      tester,
      request: const PickRequest(mimeTypes: ['image/*']),
      prepare: (dir) => File('${dir.path}/picked/${pickedScanPrefix}1/Scan.pdf')
        ..createSync(recursive: true)
        ..writeAsBytesSync([9]),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(find.text('Recently scanned here'), findsNothing);
  });

  testWidgets('explains the missing login and leads to it', (tester) async {
    final h = await _start(tester, loggedIn: false);
    await tester.pumpAndSettle();
    expect(find.text('Sign in first'), findsOneWidget);
    expect(find.text('Scan'), findsNothing);
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(h.bridge.finished, isEmpty);
  });
}
