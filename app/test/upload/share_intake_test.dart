import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/upload/share_intake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('paperdeck/share');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Map<String, String> entry(String name, {String batch = '/cache/shared/b1'}) => {
    'path': '$batch/$name',
    'name': name,
    'batch': batch,
  };

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('parses a batch and drops malformed entries', () {
    final batch = parseSharedBatch([
      entry('Rechnung.pdf'),
      {'path': '/x', 'name': ''},
      {'name': 'missing path', 'batch': '/b'},
      'garbage',
      entry('Foto.jpg'),
    ]);
    expect(batch.map((f) => f.name), ['Rechnung.pdf', 'Foto.jpg']);
    expect(batch.first.batch, '/cache/shared/b1');
    expect(parseSharedBatch(null), isEmpty);
    expect(parseSharedBatch({'path': '/x'}), isEmpty);
  });

  test('delivers pending shares from a cold start, then live shares', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'takePending') {
        return [
          [entry('a.pdf')],
          <Object?>[],
          [entry('b.pdf', batch: '/cache/shared/b2'), entry('c.png', batch: '/cache/shared/b2')],
        ];
      }
      return null;
    });
    final received = <List<String>>[];
    final subscription = ChannelShareBridge().shares.listen((b) => received.add([for (final f in b) f.name]));
    await pumpEventQueue();
    expect(received, [
      ['a.pdf'],
      ['b.pdf', 'c.png'],
    ]);

    // A later share while the app runs (onNewIntent → invokeMethod('shared')).
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('shared', [entry('d.pdf', batch: '/cache/shared/b3')])),
      (_) {},
    );
    await pumpEventQueue();
    expect(received.last, ['d.pdf']);
    expect(calls, ['takePending']);
    await subscription.cancel();
  });

  test('works without the native side', () async {
    final received = <List<SharedFile>>[];
    final subscription = ChannelShareBridge(const MethodChannel('paperdeck/share-missing')).shares.listen(received.add);
    await pumpEventQueue();
    expect(received, isEmpty);
    await ChannelShareBridge(const MethodChannel('paperdeck/share-missing')).discard('/cache/shared/b1');
    await subscription.cancel();
  });

  test('discard asks the native side to delete the batch directory', () async {
    MethodCall? seen;
    messenger.setMockMethodCallHandler(channel, (call) async {
      seen = call;
      return null;
    });
    await ChannelShareBridge().discard('/cache/shared/b1');
    expect(seen?.method, 'discard');
    expect(seen?.arguments, '/cache/shared/b1');
  });

  test('upload files read the cached copy lazily', () async {
    final dir = await Directory.systemTemp.createTemp('share_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/Kassabon.pdf');
    final files = uploadFilesForShare([SharedFile(path: file.path, name: 'Kassabon.pdf', batch: dir.path)]);
    // Not read yet: the file may only be created after the UploadFile exists.
    await file.writeAsBytes([37, 80, 68, 70]);
    expect(files.single.name, 'Kassabon.pdf');
    expect(files.single.title, 'Kassabon');
    expect(await files.single.read(), [37, 80, 68, 70]);
  });
}
