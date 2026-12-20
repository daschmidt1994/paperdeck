import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/data/repository.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/upload/add_document_sheet.dart';
import 'package:paperdeck/features/upload/scan_page_widgets.dart';
import 'package:paperdeck/features/upload/tasks_screen.dart';
import 'package:paperdeck/features/upload/upload_banner.dart';
import 'package:paperdeck/features/upload/upload_controller.dart';
import 'package:paperdeck/features/upload/upload_form.dart';
import 'package:paperdeck/features/upload/upload_queue.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

final class _File extends PlatformFile {
  _File(this.name);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  final String name;
  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList(name.codeUnits);
}

class _Scanner implements CunningDocumentScannerPlatform {
  _Scanner(this.dir);
  final Directory dir;
  bool cleaned = false;
  int scans = 0;
  @override
  Future<ScanResult?> scanDocuments({
    required int noOfPages,
    required ScannerSource scannerSource,
    required ScanOutput output,
    required AndroidScannerMode androidScannerMode,
    IosScannerOptions? iosScannerOptions,
  }) async {
    expect(scannerSource, ScannerSource.cameraAndGallery);
    expect(output, ScanOutput.images);
    expect(androidScannerMode, AndroidScannerMode.full);
    final file = File('${dir.path}/${++scans}.png');
    file.writeAsBytesSync(img.encodePng(img.Image(width: 50, height: 80)));
    return ScanResult(images: [file.path]);
  }

  @override
  Future<void> cleanCache() async => cleaned = true;
}

class _Picker extends FilePickerPlatform {
  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(type, FileType.any);
    return [_File('a.unknown'), _File('b.pdf')];
  }
}

class _Client extends Fake implements PaperlessClient {
  final acknowledged = <int>[];
  @override
  int get apiVersion => 10;
  @override
  Future<Paginated<PaperlessTask>> taskPage({
    String? taskId,
    bool? acknowledged,
    List<TaskStatus> statuses = const [],
    int page = 1,
    int? pageSize,
  }) async {
    final tasks = (await this.tasks()).where((t) => statuses.contains(t.status)).toList();
    final results = tasks.skip(page - 1).take(1).toList();
    return Paginated(count: tasks.length, results: results, next: tasks.length > page ? 'next' : null);
  }

  @override
  Future<int?> nextAsn() async => 123;
  @override
  Future<List<PaperlessTask>> tasks({String? taskId, bool? acknowledged}) async => [
    const PaperlessTask(id: 1, taskId: 'a', fileName: 'running.pdf', status: TaskStatus.pending),
    const PaperlessTask(
      id: 2,
      taskId: 'b',
      fileName: 'failed.jpg',
      status: TaskStatus.failure,
      result: 'Unsupported file',
    ),
    const PaperlessTask(id: 3, taskId: 'c', fileName: 'done.pdf', status: TaskStatus.success),
    const PaperlessTask(id: 4, taskId: 'd', fileName: 'older.pdf', status: TaskStatus.success),
  ].where((t) => !this.acknowledged.contains(t.id)).toList();
  @override
  Future<void> acknowledgeTasks(List<int> ids) async => acknowledged.addAll(ids);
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

class _Queue extends Fake implements UploadQueue {
  _Queue(this.pending);
  final bool pending;
  @override
  Future<List<QueuedUpload>> list() async => [
    if (pending) QueuedUpload(id: 'local', path: 'local', name: 'queued.pdf', created: DateTime(2026), metadata: {}),
  ];
}

const _account = ServerAccount(id: 'test', baseUrl: 'https://p.example.com', username: 'test');

Widget _app(Widget home, {String locale = 'en', PaperlessClient? client, bool editor = true, bool online = false}) =>
    ProviderScope(
      overrides: [
        clientProvider.overrideWithValue(client ?? _Client()),
        sessionProvider.overrideWithBuild((_, _) => Session(accounts: [_account], active: _account, client: client)),
        appSettingsProvider.overrideWithBuild((_, _) => AppSettings(uploadOpenEditor: editor)),
        connectivityProvider.overrideWithValue(_Network(online)),
        uploadQueueProvider.overrideWithValue(_Queue(!online)),
        for (final kind in LabelKind.values)
          labelsProvider(kind).overrideWith(
            (_) async =>
                Cached([Label(kind: kind, id: 3, name: 'Test ${kind.name}', isInboxTag: kind == LabelKind.tag)]),
          ),
        customFieldsProvider.overrideWith(
          (_) async => const Cached([
            CustomField(id: 4, name: 'Number', dataType: CustomFieldType.integer),
            CustomField(id: 5, name: 'Paid', dataType: CustomFieldType.boolean),
          ]),
        ),
      ],
      child: MaterialApp(
        locale: Locale(locale),
        theme: AppTheme.dark(),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
        builder: (_, child) => Column(
          children: [
            Expanded(child: child!),
            const UploadBanner(),
          ],
        ),
      ),
    );

Widget _addButton() => Builder(
  builder: (context) => Scaffold(
    body: IconButton(onPressed: () => showAddDocumentSheet(context), icon: const Icon(Icons.add)),
  ),
);

/// Previews are computed in isolates, which need real time: pump until every shimmer is gone.
Future<void> settle(WidgetTester tester) async {
  var quiet = 0;
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 400));
    quiet = find.byType(ScanShimmer).evaluate().isEmpty ? quiet + 1 : 0;
    if (quiet == 3) return;
  }
  fail('previews were not computed');
}

void main() {
  testWidgets('review adds, rotates, reorders and removes scanned pages before cleaning up', (tester) async {
    final original = CunningDocumentScannerPlatform.instance;
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() {
      CunningDocumentScannerPlatform.instance = original;
      dir.deleteSync(recursive: true);
    });
    final scanner = _Scanner(dir);
    CunningDocumentScannerPlatform.instance = scanner;
    await tester.pumpWidget(_app(_addButton()));
    await settle(tester);
    for (final finder in [
      find.byIcon(Icons.add),
      find.text('Scanner'),
      find.byIcon(Icons.rotate_right),
      find.text('Add pages'),
    ]) {
      await tester.tap(finder);
      await settle(tester);
    }
    expect(scanner.scans, 2);
    // Enhanced previews are shown and the exported size is estimated once all of them are known.
    expect(find.byType(ScanShimmer), findsNothing);
    expect(find.textContaining('≈'), findsOneWidget);
    expect(find.text('Document'), findsNWidgets(3)); // segment + one chip per page
    await tester.tap(find.text('Black & white'));
    await settle(tester);
    expect(find.text('Black & white'), findsNWidgets(3)); // segment + one chip per page
    // A page can override the document mode.
    await tester.tap(find.widgetWithText(ActionChip, 'Black & white').first);
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Color'));
    await settle(tester);
    expect(find.widgetWithText(ActionChip, 'Color'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Black & white'), findsOneWidget);
    // Opening a page shows the full-screen viewer, which can be left again.
    await tester.tap(find.byTooltip('Open page').first);
    await settle(tester);
    expect(find.text('Page 1 of 2'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    expect(tester.widgetList<RotatedBox>(find.byType(RotatedBox)).map((box) => box.quarterTurns), [1, 0]);
    final handle = find.byIcon(Icons.drag_handle).first;
    final drag = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    await drag.moveBy(const Offset(0, 24));
    await tester.pump();
    await drag.moveBy(const Offset(0, 94));
    await settle(tester);
    await drag.up();
    await settle(tester);
    expect(tester.widgetList<RotatedBox>(find.byType(RotatedBox)).map((box) => box.quarterTurns), [0, 1]);
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await settle(tester);
    expect(find.text('Page 2'), findsNothing);
    expect(scanner.cleaned, isFalse);
    await tester.pageBack();
    await settle(tester);
    expect(scanner.cleaned, isTrue);
  });

  for (final editor in [false, true]) {
    testWidgets('multi-file picker sends each file and displays server errors (editor $editor)', (tester) async {
      final original = FilePickerPlatform.instance;
      addTearDown(() => FilePickerPlatform.instance = original);
      FilePickerPlatform.instance = _Picker();
      final fake = FakeAdapter()
        ..on(
          'POST',
          '/api/documents/post_document/',
          (r) => r.body!.contains('a.unknown')
              ? FakeResponse(
                  400,
                  json: {
                    'document': ['Unsupported file type'],
                  },
                )
              : FakeResponse(200, json: 'task'),
        )
        ..on(
          'GET',
          '/api/tasks/',
          (r) => FakeResponse(
            200,
            json: [
              {
                'id': 42,
                'status': 'success',
                'task_id': 'task',
                'related_document_ids': [2],
              },
            ],
          ),
        );
      final client = PaperlessClient(baseUrl: _account.baseUrl, token: 't', dio: fakeDio(fake));
      await tester.pumpWidget(_app(_addButton(), client: client, editor: editor, online: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Upload file'));
      await tester.pumpAndSettle();
      if (editor) {
        expect(find.text('a.unknown, b.pdf'), findsOneWidget);
        await tester.ensureVisible(find.byType(FilterChip));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(FilterChip));
        await tester.tap(find.text('Upload'));
        await tester.pumpAndSettle();
      }
      final posts = fake.requests.where((r) => r.method == 'POST').toList();
      expect(posts, hasLength(2));
      for (final (index, title) in ['a', 'b'].indexed) {
        expect(posts[index].body, contains('name="title"\r\n\r\n$title\r\n'));
        expect(posts[index].body!.contains('name="tags"\r\n\r\n3'), editor);
      }
      expect(find.text('document: Unsupported file type'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('Open document'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('global banner can cancel a pending file and dismiss the result', (tester) async {
    await tester.pumpWidget(_app(const Scaffold()));
    await tester.pumpAndSettle();
    final scope = ProviderScope.containerOf(tester.element(find.byType(UploadBanner)));
    final read = Completer<Uint8List>();
    final uploading = scope.read(uploadControllerProvider.notifier).submit([
      UploadFile('pending.pdf', () => read.future),
    ], const UploadMetadata());
    await tester.pump();
    expect(find.text('pending.pdf'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    read.complete(Uint8List(1));
    await uploading;
    await tester.pumpAndSettle();
    expect(find.text('Upload cancelled'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('pending.pdf'), findsNothing);
  });

  testWidgets('German add sheet offers the scanner, the file picker and the receipt scanner', (tester) async {
    await tester.pumpWidget(_app(_addButton(), locale: 'de'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('Dokument hinzufügen'), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(3));
    expect(find.text('Scanner'), findsOneWidget);
    expect(find.text('Datei hochladen'), findsOneWidget);
    expect(find.text('Kassenbon (QR-Code)'), findsOneWidget);
  });

  testWidgets('form returns title, inbox tag, suggested ASN and typed values', (tester) async {
    UploadMetadata? metadata;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                metadata = await Navigator.push<UploadMetadata>(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        UploadForm(files: [UploadFile('test.name.pdf', () async => throw StateError('unneeded'))]),
                  ),
                );
              },
              child: const Text('edit'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('edit'));
    await tester.pumpAndSettle();
    expect(find.text('test.name'), findsOneWidget);
    for (final finder in [find.byType(FilterChip), find.byTooltip('Next ASN'), find.text('Custom fields')]) {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.text('Number'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '27');
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();
    expect(metadata?.title, 'test.name');
    expect(metadata?.tags, [3]);
    expect(metadata?.archiveSerialNumber, 123);
    expect(metadata?.customFields, {4: 27});
  });

  testWidgets('load more and acknowledge an individual task on the next page', (tester) async {
    final client = _Client();
    await tester.pumpWidget(_app(const TasksScreen(), client: client));
    await tester.pumpAndSettle();
    expect(find.text('older.pdf'), findsNothing);
    await tester.ensureVisible(find.text('Load more'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('older.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Acknowledge').last);
    await tester.pumpAndSettle();
    expect(client.acknowledged, [4]);
    expect(find.text('done.pdf'), findsOneWidget);
  });

  testWidgets('queue stays above server groups and acknowledgment excludes running tasks', (tester) async {
    final client = _Client();
    await tester.pumpWidget(_app(const TasksScreen(), client: client));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('queued.pdf')).dy, lessThan(tester.getTopLeft(find.text('running.pdf')).dy));
    expect(find.text('Unsupported file'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.done_all));
    await tester.pumpAndSettle();
    expect(client.acknowledged, [2, 3, 4]);
    expect(find.text('running.pdf'), findsOneWidget);
    expect(find.text('failed.jpg'), findsNothing);
  });
}
