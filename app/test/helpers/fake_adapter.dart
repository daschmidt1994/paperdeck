import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Recorded request of [FakeAdapter].
class RecordedRequest {
  RecordedRequest(this.options, this.body);
  final RequestOptions options;
  final String? body;

  String get method => options.method;
  String get path => options.uri.path;
  Map<String, dynamic> get query => options.uri.queryParameters;
}

typedef FakeHandler = FakeResponse Function(RecordedRequest request);

class FakeResponse {
  FakeResponse(this.status, {Object? json, List<int>? bytes, this.headers = const {}})
    : body = bytes ?? (json == null ? <int>[] : utf8.encode(jsonEncode(json))),
      isJson = json != null;

  final int status;
  final List<int> body;
  final bool isJson;
  final Map<String, List<String>> headers;
}

/// In-memory HTTP adapter for Dio: routes `METHOD /path` to handlers and records every request.
class FakeAdapter implements HttpClientAdapter {
  final Map<String, FakeHandler> routes = {};
  final List<RecordedRequest> requests = [];

  void on(String method, String path, FakeHandler handler) => routes['$method $path'] = handler;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    String? body;
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      body = utf8.decode(chunks.expand((c) => c).toList(), allowMalformed: true);
    }
    final req = RecordedRequest(options, body);
    requests.add(req);
    final handler = routes['${options.method} ${options.uri.path}'];
    if (handler == null) {
      return ResponseBody.fromString('{"detail":"Not found."}', 404, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    final r = handler(req);
    return ResponseBody.fromBytes(r.body, r.status, headers: {
      if (r.isJson) Headers.contentTypeHeader: [Headers.jsonContentType],
      ...r.headers,
    });
  }

  @override
  void close({bool force = false}) {}
}

Dio fakeDio(FakeAdapter adapter, {String baseUrl = 'https://paperless.example.com'}) =>
    Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = adapter;
