import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/receipts/receipt_download.dart';

import '../helpers/fake_adapter.dart';

Uint8List _bytes(List<int> head, {int length = 64}) => Uint8List(length)..setRange(0, head.length, head);

final _pdf = _bytes('%PDF-1.7'.codeUnits);
final _uri = Uri.parse('https://shop.example.com/receipt/42');

Dio _dio(FakeAdapter adapter) => plainReceiptDio()..httpClientAdapter = adapter;

void main() {
  test('downloads a PDF and does not send credentials', () async {
    final adapter = FakeAdapter()..on('GET', '/receipt/42', (_) => FakeResponse(200, bytes: _pdf));
    final file = await downloadReceipt(_uri, dio: _dio(adapter));
    expect(file.type, ReceiptFileType.pdf);
    expect(file.bytes, _pdf);
    final headers = adapter.requests.single.options.headers.keys.map((k) => k.toLowerCase());
    expect(headers, isNot(contains('authorization')));
    expect(headers, isNot(contains('cookie')));
  });

  test('decides by magic bytes, not by content type', () async {
    final png = _bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    final adapter = FakeAdapter()
      ..on(
        'GET',
        '/receipt/42',
        (_) => FakeResponse(
          200,
          bytes: png,
          headers: {
            'content-type': ['text/html'],
          },
        ),
      );
    expect((await downloadReceipt(_uri, dio: _dio(adapter))).type, ReceiptFileType.png);
  });

  test('sniffs jpeg, webp and heic', () {
    expect(ReceiptFileType.sniff(_bytes([0xFF, 0xD8, 0xFF, 0xE0])), ReceiptFileType.jpeg);
    expect(ReceiptFileType.sniff(_bytes([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits])), ReceiptFileType.webp);
    expect(ReceiptFileType.sniff(_bytes([0, 0, 0, 24, ...'ftypheic'.codeUnits])), ReceiptFileType.heic);
    expect(ReceiptFileType.sniff(Uint8List.fromList('<html>'.codeUnits)), isNull);
  });

  test('rejects HTML', () async {
    final adapter = FakeAdapter()
      ..on('GET', '/receipt/42', (_) => FakeResponse(200, bytes: '<!doctype html><html></html>'.codeUnits));
    await expectLater(
      downloadReceipt(_uri, dio: _dio(adapter)),
      throwsA(isA<ReceiptDownloadException>().having((e) => e.error, 'error', ReceiptDownloadError.unsupported)),
    );
  });

  test('rejects files above 25 MB', () async {
    final big = _bytes('%PDF-'.codeUnits, length: receiptMaxBytes + 1);
    final adapter = FakeAdapter()..on('GET', '/receipt/42', (_) => FakeResponse(200, bytes: big));
    await expectLater(
      downloadReceipt(_uri, dio: _dio(adapter)),
      throwsA(isA<ReceiptDownloadException>().having((e) => e.error, 'error', ReceiptDownloadError.tooLarge)),
    );
  });

  test('reports HTTP errors with the status code', () async {
    final adapter = FakeAdapter()..on('GET', '/receipt/42', (_) => FakeResponse(404, bytes: const [1]));
    await expectLater(
      downloadReceipt(_uri, dio: _dio(adapter)),
      throwsA(isA<ReceiptDownloadException>().having((e) => e.statusCode, 'status', 404)),
    );
  });
}
