import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paperdeck/features/pick/pick_bridge.dart';
import 'package:paperdeck/features/pick/picked_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('file names come from the title and are safe', () {
    expect(pickedFileName('Rechnung März', 'pdf'), 'Rechnung März.pdf');
    expect(pickedFileName('a/b\\c:d*e?f"g<h>i|j\n', 'pdf'), 'a_b_c_d_e_f_g_h_i_j_.pdf');
    expect(pickedFileName('../../etc/passwd', 'pdf'), '_.._etc_passwd.pdf');
    expect(pickedFileName('Invoice.PDF', 'pdf'), 'Invoice.pdf');
    expect(pickedFileName('  ... ', 'pdf'), 'document.pdf');
    expect(pickedFileName('', 'jpg'), 'document.jpg');
    expect(utf8.encode(pickedFileName('€' * 300, 'pdf')).length, lessThanOrEqualTo(204));
  });

  test('extension follows the delivered type', () {
    expect(pickedExtension('application/pdf', 'letter.docx'), 'pdf');
    expect(pickedExtension('image/jpeg', 'IMG_1.JPEG'), 'jpeg');
    expect(pickedExtension('image/jpeg'), 'jpg');
    expect(pickedExtension('image/png', 'wrong.jpg'), 'png');
  });

  test('a request matches exact, subtype and any-type patterns', () {
    const request = PickRequest(mimeTypes: ['application/pdf', 'image/*']);
    expect(request.accepts('application/pdf'), isTrue);
    expect(request.accepts('image/png'), isTrue);
    expect(request.accepts('text/plain'), isFalse);
    expect(const PickRequest().accepts('text/plain'), isTrue);
    expect(PickRequest.fromMap(null), isNull);
    expect(PickRequest.fromMap({'mimeTypes': <String>[]})!.mimeTypes, ['*/*']);
  });

  test('old picks are removed, names stay unique within a pick', () async {
    final cache = await Directory.systemTemp.createTemp('picked_test');
    addTearDown(() => cache.delete(recursive: true));
    final first = await PickedDirectory.create(cache);
    final a = await first.write(Uint8List(1), title: 'Scan', mimeType: 'application/pdf');
    final b = await first.write(Uint8List(2), title: 'scan', mimeType: 'application/pdf');
    expect([a.name, b.name], ['Scan.pdf', 'scan (2).pdf']);

    await PickedDirectory.create(cache);
    expect(first.directory.existsSync(), isTrue);
    await PickedDirectory.create(cache, now: DateTime.now().add(const Duration(days: 2)));
    expect(first.directory.existsSync(), isFalse);
    expect(Directory('${cache.path}/picked').listSync(), hasLength(1));
  });

  test('recent scans: only scan picks of the last hours, newest first', () async {
    final cache = await Directory.systemTemp.createTemp('picked_test');
    addTearDown(() => cache.delete(recursive: true));
    expect(await recentScans(cache), isEmpty);
    final document = await PickedDirectory.create(cache);
    await document.write(Uint8List(1), title: 'Invoice', mimeType: 'application/pdf');
    final first = await PickedDirectory.create(cache, scan: true);
    final older = await first.write(Uint8List(1), title: 'Scan 1', mimeType: 'application/pdf');
    File(older.path).setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 5)));
    final second = await PickedDirectory.create(cache, scan: true);
    final newer = await second.write(Uint8List(1), title: 'Scan 2', mimeType: 'image/jpeg');
    expect(p.basename(second.directory.path), startsWith(pickedScanPrefix));

    final scans = await recentScans(cache);
    expect(scans.map((s) => s.file.path), [newer.path, older.path]);
    expect(scans.map((s) => s.file.mimeType), ['image/jpeg', 'application/pdf']);
    expect(await recentScans(cache, now: DateTime.now().add(const Duration(hours: 13))), isEmpty);
  });

  test('the channel bridge speaks the protocol of PickActivity', () async {
    const channel = MethodChannel('paperdeck/pick');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'getRequest'
          ? {
              'mimeTypes': ['application/pdf'],
              'allowMultiple': true,
            }
          : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const bridge = ChannelPickBridge();
    final request = await bridge.request();
    expect(request!.mimeTypes, ['application/pdf']);
    expect(request.allowMultiple, isTrue);
    await bridge.finish([const PickedFile(path: '/c/picked/x/a.pdf', name: 'a.pdf', mimeType: 'application/pdf')]);
    await bridge.cancel();
    expect(calls.map((c) => c.method), ['getRequest', 'finish', 'cancel']);
    expect(calls[1].arguments, {
      'paths': ['/c/picked/x/a.pdf'],
      'names': ['a.pdf'],
      'mimeTypes': ['application/pdf'],
    });
    expect(await const ChannelPickBridge(MethodChannel('paperdeck/none')).request(), isNull);
  });
}
