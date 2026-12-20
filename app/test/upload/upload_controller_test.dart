import 'dart:async';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/api_exception.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/upload/upload_controller.dart';
import 'package:paperdeck/features/upload/upload_queue.dart';

class _Client extends Fake implements PaperlessClient {
  int posts = 0, polls = 0;
  bool block = false;
  ApiException? error;
  Future<List<PaperlessTask>> Function(int) response = (_) async => [];

  @override
  Future<String> uploadDocument({
    required List<int> bytes,
    required String fileName,
    String? title,
    DateTime? created,
    int? correspondent,
    int? documentType,
    int? storagePath,
    List<int> tags = const [],
    int? archiveSerialNumber,
    Map<int, Object?> customFields = const {},
    void Function(int, int)? onProgress,
    CancelToken? cancelToken,
  }) async {
    posts++;
    onProgress?.call(1, 2);
    if (block) {
      await cancelToken!.whenCancel;
      throw ApiException(ApiErrorKind.cancelled);
    }
    if (error != null) throw error!;
    return 'uuid';
  }

  @override
  Future<List<PaperlessTask>> tasks({String? taskId, bool? acknowledged}) {
    if (taskId != 'uuid') throw StateError('Unexpected task ID');
    return response(++polls);
  }
}

class _Network extends Fake implements Connectivity {
  bool online = true;
  final stream = StreamController<List<ConnectivityResult>>.broadcast();
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => stream.stream;
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    online ? ConnectivityResult.wifi : ConnectivityResult.none,
  ];
}

class _Queue extends Fake implements UploadQueue {
  final entries = <QueuedUpload>[];
  Completer<void>? writing;
  @override
  Future<QueuedUpload?> find(String id) async => entries.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> pause(String id) async {
    final item = (await find(id))!;
    entries[entries.indexOf(item)] = QueuedUpload(
      id: id,
      path: id,
      name: item.name,
      created: item.created,
      metadata: item.metadata,
      paused: true,
    );
  }

  @override
  Future<List<QueuedUpload>> list() async => entries.toList();
  @override
  Future<void> save(String id, String name, Uint8List bytes, UploadMetadata metadata) async {
    if (writing != null) await writing!.future;
    entries.add(QueuedUpload(id: id, path: id, name: name, created: DateTime.now(), metadata: metadata.toJson()));
  }

  @override
  Future<void> remove(QueuedUpload item) async => entries.remove(item);
  @override
  UploadFile source(QueuedUpload item) => _file;
}

final _file = UploadFile('test.pdf', () async => Uint8List(2));

// WidgetTester drives the fake async clock, including the controller's timers.
void main() {
  late _Client client;
  late _Network network;
  late _Queue queue;
  late ProviderContainer container;
  late UploadController controller;
  UploadStatus current() => container.read(uploadControllerProvider).single;
  Future<void> start(WidgetTester tester, {bool pending = false}) async {
    client = _Client();
    network = _Network();
    queue = _Queue();
    if (pending) await queue.save('old', 'test.pdf', Uint8List(1), const UploadMetadata());
    container = ProviderContainer(
      overrides: [
        clientProvider.overrideWithValue(client),
        connectivityProvider.overrideWithValue(network),
        uploadQueueProvider.overrideWithValue(queue),
      ],
    );
    container.listen(uploadControllerProvider, (_, _) {});
    controller = container.read(uploadControllerProvider.notifier);
    await tester.pump();
  }

  Future<void> send() => controller.submit([_file], const UploadMetadata());

  testWidgets('empty, offline and pending responses back off to 10 seconds then open the related document', (
    tester,
  ) async {
    await start(tester);
    client.response = (n) async => switch (n) {
      1 => [],
      2 => throw ApiException(ApiErrorKind.network),
      3 => [const PaperlessTask(id: 1, taskId: 'uuid', status: TaskStatus.started)],
      _ => [
        const PaperlessTask(id: 1, taskId: 'uuid', status: TaskStatus.success, relatedDocumentIds: [42]),
      ],
    };
    await send();
    expect(current().phase, UploadPhase.processing);
    for (final seconds in [2, 4, 8, 10]) {
      final before = client.polls;
      await tester.pump(Duration(seconds: seconds - 1));
      expect(client.polls, before);
      await tester.pump(const Duration(seconds: 1));
      expect(client.polls, before + 1);
    }
    expect(client.posts, 1);
    expect(queue.entries, isEmpty);
    expect(current().phase, UploadPhase.success);
    expect(current().documentId, 42);
    container.dispose();
  });

  testWidgets('failure preserves the Paperless error and stops polling', (tester) async {
    await start(tester);
    client.response = (_) async => [
      const PaperlessTask(id: 1, taskId: 'uuid', status: TaskStatus.failure, result: 'duplicate'),
    ];
    await send();
    await tester.pump(const Duration(seconds: 2));
    expect(current().phase, UploadPhase.failed);
    expect(current().error, 'duplicate');
    await tester.pump(const Duration(minutes: 6));
    expect(client.polls, 1);
    container.dispose();
  });

  testWidgets('deadline stops polling without re-submission', (tester) async {
    await start(tester);
    await send();
    await tester.pump(const Duration(minutes: 5));
    expect(current().phase, UploadPhase.timedOut);
    final calls = client.polls;
    await tester.pump(const Duration(minutes: 1));
    expect(client.polls, calls);
    expect(client.posts, 1);
    container.dispose();
  });

  testWidgets('cancellation interrupts a transfer and never queues it', (tester) async {
    await start(tester);
    client.block = true;
    final sending = send();
    await tester.pump();
    expect(current().progress, .5);
    controller.cancel(current().id);
    await sending;
    expect(current().phase, UploadPhase.cancelled);
    expect(queue.entries, isEmpty);
    container.dispose();
  });

  testWidgets('cancelling a queued transfer keeps the copy until explicit retry', (tester) async {
    await start(tester);
    network.online = false;
    await send();
    client.block = true;
    network.online = true;
    network.stream.add([ConnectivityResult.wifi]);
    await tester.pump();
    controller.cancel(current().id);
    await tester.pump();
    expect(current().phase, UploadPhase.cancelled);
    expect(queue.entries.single.paused, isTrue);
    client.block = false;
    await controller.retryPending();
    expect(client.posts, 1);
    await controller.retry(queue.entries.single);
    expect(client.posts, 2);
    expect(queue.entries, isEmpty);
    container.dispose();
  });

  testWidgets('a reconnect during an offline write does not strand the new file', (tester) async {
    await start(tester);
    network.online = false;
    queue.writing = Completer<void>();
    final sending = send();
    await tester.pump();
    network.online = true;
    network.stream.add([ConnectivityResult.wifi]);
    await tester.pump();
    queue.writing!.complete();
    await sending;
    await tester.pump();
    expect(client.posts, 1);
    expect(queue.entries, isEmpty);
    expect(current().phase, UploadPhase.processing);
    container.dispose();
  });

  testWidgets('startup drains pending entries and disposal cancels timers', (tester) async {
    await start(tester, pending: true);
    expect(client.posts, 1);
    expect(queue.entries, isEmpty);
    container.dispose();
    await tester.pump(const Duration(minutes: 1));
    expect(client.polls, 0);
  });

  testWidgets('offline and network errors queue, reconnect retries once per entry', (tester) async {
    await start(tester);
    network.online = false;
    await send();
    expect(client.posts, 0);
    expect(current().phase, UploadPhase.queued);
    network.online = true;
    client.error = ApiException(ApiErrorKind.network);
    await send();
    expect(queue.entries, hasLength(2));
    client.error = null;
    network.stream
      ..add([ConnectivityResult.wifi])
      ..add([ConnectivityResult.mobile]);
    await tester.pump();
    expect(client.posts, 3);
    expect(queue.entries, isEmpty);
    container.dispose();
  });
}
