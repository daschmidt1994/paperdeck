import 'dart:async';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/data/repository.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/upload/add_document_sheet.dart';
import 'package:paperdeck/features/upload/tasks_screen.dart';
import 'package:paperdeck/features/upload/upload_banner.dart';
import 'package:paperdeck/features/upload/upload_controller.dart';
import 'package:paperdeck/features/upload/upload_form.dart';
import 'package:paperdeck/features/upload/upload_queue.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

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

class _Offline extends Fake implements Connectivity {
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => const Stream.empty();
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [ConnectivityResult.none];
}

class _Queue extends Fake implements UploadQueue {
  @override
  Future<List<QueuedUpload>> list() async => [
    QueuedUpload(id: 'local', path: 'local', name: 'queued.pdf', created: DateTime(2026), metadata: {}),
  ];
}

Widget _app(Widget home, {String locale = 'en', _Client? client}) => ProviderScope(
  overrides: [
    clientProvider.overrideWithValue(client ?? _Client()),
    connectivityProvider.overrideWithValue(_Offline()),
    uploadQueueProvider.overrideWithValue(_Queue()),
    for (final kind in LabelKind.values)
      labelsProvider(kind).overrideWith(
        (_) async => Cached([Label(kind: kind, id: 3, name: 'Test ${kind.name}', isInboxTag: kind == LabelKind.tag)]),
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

void main() {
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

  testWidgets('German add sheet offers exactly the scanner and the file picker', (tester) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: IconButton(onPressed: () => showAddDocumentSheet(context), icon: const Icon(Icons.add)),
          ),
        ),
        locale: 'de',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('Dokument hinzufügen'), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(2));
    expect(find.text('Scanner'), findsOneWidget);
    expect(find.text('Datei hochladen'), findsOneWidget);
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
