import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

const receiptMaxBytes = 25 * 1024 * 1024;
const receiptTimeout = Duration(seconds: 30);

enum ReceiptFileType {
  pdf('pdf'),
  jpeg('jpg'),
  png('png'),
  webp('webp'),
  heic('heic');

  const ReceiptFileType(this.extension);
  final String extension;

  bool get isImage => this != pdf;

  /// Decides by magic bytes; the Content-Type header is not trusted.
  static ReceiptFileType? sniff(Uint8List b) {
    bool at(int offset, String ascii) {
      if (b.length < offset + ascii.length) return false;
      for (var i = 0; i < ascii.length; i++) {
        if (b[offset + i] != ascii.codeUnitAt(i)) return false;
      }
      return true;
    }

    if (at(0, '%PDF-')) return pdf;
    if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return jpeg;
    if (b.length > 8 && b[0] == 0x89 && at(1, 'PNG\r\n') && b[6] == 0x1A && b[7] == 0x0A) return png;
    if (at(0, 'RIFF') && at(8, 'WEBP')) return webp;
    if (at(4, 'ftyp') && const ['heic', 'heix', 'heim', 'heis', 'hevc', 'hevx', 'mif1', 'msf1'].any((e) => at(8, e))) {
      return heic;
    }
    return null;
  }
}

class ReceiptFile {
  const ReceiptFile(this.bytes, this.type);
  final Uint8List bytes;
  final ReceiptFileType type;
}

enum ReceiptDownloadError { network, status, tooLarge, unsupported, timeout, cancelled }

class ReceiptDownloadException implements Exception {
  const ReceiptDownloadException(this.error, {this.statusCode});
  final ReceiptDownloadError error;
  final int? statusCode;

  @override
  String toString() => 'ReceiptDownloadException($error${statusCode == null ? '' : ', $statusCode'})';
}

/// A plain Dio: no base URL, no interceptors and no credentials, so nothing of the Paperless
/// session can leak to a third-party host. TLS verification stays at the platform default.
Dio plainReceiptDio() => Dio(
  BaseOptions(
    connectTimeout: receiptTimeout,
    receiveTimeout: receiptTimeout,
    sendTimeout: receiptTimeout,
    followRedirects: true,
    maxRedirects: 5,
    responseType: ResponseType.stream,
    validateStatus: (_) => true,
  ),
);

/// Downloads a receipt link (PDF or image only, at most [receiptMaxBytes]).
Future<ReceiptFile> downloadReceipt(Uri uri, {Dio? dio, CancelToken? cancelToken}) async {
  final client = dio ?? plainReceiptDio();
  try {
    return await _download(client, uri, cancelToken).timeout(receiptTimeout);
  } on TimeoutException {
    cancelToken?.cancel();
    throw const ReceiptDownloadException(ReceiptDownloadError.timeout);
  } on DioException catch (e) {
    if (CancelToken.isCancel(e)) throw const ReceiptDownloadException(ReceiptDownloadError.cancelled);
    final timedOut =
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout;
    throw ReceiptDownloadException(timedOut ? ReceiptDownloadError.timeout : ReceiptDownloadError.network);
  } finally {
    if (dio == null) client.close();
  }
}

Future<ReceiptFile> _download(Dio dio, Uri uri, CancelToken? cancelToken) async {
  final response = await dio.getUri<ResponseBody>(
    uri,
    cancelToken: cancelToken,
    options: Options(headers: {'Accept': 'application/pdf, image/*;q=0.9, */*;q=0.1'}),
  );
  final status = response.statusCode ?? 0;
  final body = response.data!;
  if (status < 200 || status >= 300) {
    unawaited(body.stream.drain<void>().catchError((Object _) {}));
    throw ReceiptDownloadException(ReceiptDownloadError.status, statusCode: status);
  }
  final declared = int.tryParse(response.headers.value(Headers.contentLengthHeader) ?? '');
  if (declared != null && declared > receiptMaxBytes) {
    cancelToken?.cancel();
    throw const ReceiptDownloadException(ReceiptDownloadError.tooLarge);
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in body.stream) {
    builder.add(chunk);
    if (builder.length > receiptMaxBytes) {
      throw const ReceiptDownloadException(ReceiptDownloadError.tooLarge);
    }
  }
  final bytes = builder.takeBytes();
  final type = ReceiptFileType.sniff(bytes);
  if (type == null) throw const ReceiptDownloadException(ReceiptDownloadError.unsupported);
  return ReceiptFile(bytes, type);
}
