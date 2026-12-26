import 'dart:io';

import 'package:dio/dio.dart';

enum ApiErrorKind {
  /// No connection, DNS failure, timeout.
  network,

  /// The server presented a certificate the device does not trust. [ApiException.certificateSha256] is set.
  untrustedCertificate,
  unauthorized,
  forbidden,
  notFound,

  /// 400 with field errors (see [ApiException.fieldErrors]).
  validation,

  /// The server does not support the requested API version or feature.
  unsupported,
  server,
  cancelled,
  unknown,
}

class ApiException implements Exception {
  ApiException(this.kind, {this.statusCode, this.message, this.fieldErrors = const {}, this.certificateSha256});

  final ApiErrorKind kind;
  final int? statusCode;

  /// Server-provided detail text (never contains secrets; Paperless returns `{"detail": ...}`).
  final String? message;
  final Map<String, List<String>> fieldErrors;
  final String? certificateSha256;

  bool get isOfflineError => kind == ApiErrorKind.network;

  /// First field error or the detail message, for snackbars.
  String? get firstMessage {
    if (message != null && message!.isNotEmpty) return message;
    for (final e in fieldErrors.entries) {
      if (e.value.isNotEmpty) return e.key == 'non_field_errors' ? e.value.first : '${e.key}: ${e.value.first}';
    }
    return null;
  }

  @override
  String toString() => 'ApiException($kind, status: $statusCode, message: $message)';

  static ApiException from(Object error, {String? certificateSha256}) {
    if (error is ApiException) return error;
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.cancel:
          return ApiException(ApiErrorKind.cancelled);
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.transformTimeout:
        case DioExceptionType.connectionError:
          return ApiException(ApiErrorKind.network, message: _innerMessage(error.error));
        case DioExceptionType.badCertificate:
          return ApiException(ApiErrorKind.untrustedCertificate, certificateSha256: certificateSha256);
        case DioExceptionType.badResponse:
          return _fromResponse(error.response);
        case DioExceptionType.unknown:
          final inner = error.error;
          if (inner is HandshakeException || inner is TlsException) {
            return ApiException(ApiErrorKind.untrustedCertificate, certificateSha256: certificateSha256);
          }
          if (inner is SocketException || inner is HttpException) {
            return ApiException(ApiErrorKind.network, message: _innerMessage(inner));
          }
          return ApiException(ApiErrorKind.unknown, message: _innerMessage(inner));
      }
    }
    if (error is SocketException) return ApiException(ApiErrorKind.network, message: error.message);
    if (error is HandshakeException) {
      return ApiException(ApiErrorKind.untrustedCertificate, certificateSha256: certificateSha256);
    }
    return ApiException(ApiErrorKind.unknown, message: error.toString());
  }

  static String? _innerMessage(Object? e) => switch (e) {
    SocketException(:final message) => message,
    HttpException(:final message) => message,
    null => null,
    _ => e.toString(),
  };

  static ApiException _fromResponse(Response<dynamic>? r) {
    final status = r?.statusCode;
    final data = r?.data;
    String? detail;
    final fields = <String, List<String>>{};
    if (data is Map) {
      for (final e in data.entries) {
        final v = e.value;
        if (e.key == 'detail') {
          detail = v?.toString();
        } else if (v is List) {
          fields[e.key.toString()] = v.map((x) => x.toString()).toList();
        } else if (v is String) {
          fields[e.key.toString()] = [v];
        }
      }
    } else if (data is List && data.isNotEmpty) {
      detail = data.first.toString();
    }
    // Some Paperless permission checks return a plain HttpResponseForbidden.
    if (status == 403 && data is String && data.length <= 512 && !data.contains('<')) {
      detail = data.trim();
    }
    final kind = switch (status) {
      401 => ApiErrorKind.unauthorized,
      403 => ApiErrorKind.forbidden,
      404 => ApiErrorKind.notFound,
      400 => ApiErrorKind.validation,
      406 => ApiErrorKind.unsupported,
      final int s when s >= 500 => ApiErrorKind.server,
      _ => ApiErrorKind.unknown,
    };
    return ApiException(kind, statusCode: status, message: detail, fieldErrors: fields);
  }
}
