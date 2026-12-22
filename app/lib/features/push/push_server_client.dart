import 'package:dio/dio.dart';

import '../../core/api/api_exception.dart';

typedef Json = Map<String, dynamic>;

/// Dedicated client. Never forward a push or Paperless token to a redirect.
class PushServerClient {
  PushServerClient({required String baseUrl, required String token, Dio? dio})
    : _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = '${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/api/v1/'
      ..headers = {'Authorization': 'Bearer $token'}
      ..followRedirects = false
      ..connectTimeout = const Duration(seconds: 12)
      ..receiveTimeout = const Duration(seconds: 30);
  }
  final Dio _dio;
  void close() => _dio.close();

  Future<T> _request<T>(
    String path, {
    String method = 'GET',
    Json? data,
    Json? query,
    bool keepDetail = false,
  }) async {
    try {
      final response = await _dio.request<dynamic>(
        path,
        data: data,
        queryParameters: query,
        options: Options(method: method),
      );
      return response.data as T;
    } on DioException catch (e) {
      // Validation errors can echo request fields. Do not retain them.
      final status = e.response?.statusCode;
      // Reminder validation texts are written by the server ("invalid reminder: …") and are shown inline.
      final body = e.response?.data;
      final detail = keepDetail && body is Map && body['detail'] is String
          ? body['detail'] as String
          : null;
      throw ApiException(
        switch (status) {
          400 || 409 || 422 => ApiErrorKind.validation,
          _ => ApiException.from(e).kind,
        },
        statusCode: status,
        message: detail,
      );
    }
  }

  Future<List<Json>> _list(String path) async =>
      (await _request<List>(path)).cast<Json>();
  Future<Json> status() => _request('status');
  Future<Json> me() => _request('me');
  Future<String> vapidPublicKey() async =>
      (await _request<Json>('vapid'))['public_key'] as String;
  Future<List<Json>> listInstances() => _list('instances');
  Future<Json> createInstance({
    required String name,
    required String baseUrl,
    required String token,
  }) => _request(
    'instances',
    method: 'POST',
    data: {'name': name, 'base_url': baseUrl, 'token': token},
  );
  Future<Json> setupWorkflow(String id, {String? webhookSecret}) => _request(
    'instances/$id/paperless-workflow',
    method: 'POST',
    data: {
      'rotate_secret': webhookSecret == null,
      'webhook_secret': ?webhookSecret,
    },
  );

  Future<List<Json>> listDevices() => _list('devices');
  Future<Json> getDevice(String id) => _request('devices/$id');
  Future<Json> registerDevice({
    required String name,
    required String transport,
    required String instanceId,
    required Json subscription,
    Json preferences = const {},
  }) => _request(
    'devices',
    method: 'POST',
    data: {
      ...preferences,
      ...subscription,
      'name': name,
      'platform': transport == 'apns' ? 'ios' : 'android',
      'transport': transport,
      'instance_ids': [instanceId],
    },
  );
  Future<Json> patchDevice(String id, Json fields) =>
      _request('devices/$id', method: 'PATCH', data: fields);
  Future<void> deleteDevice(String id) =>
      _request('devices/$id', method: 'DELETE');
  Future<Json> testDevice(String id) =>
      _request('devices/$id/test', method: 'POST');

  Future<List<Json>> listRules() => _list('rules');
  Future<Json> getRule(String id) => _request('rules/$id');
  Future<Json> createRule(Json fields) =>
      _request('rules', method: 'POST', data: fields);
  Future<Json> patchRule(String id, Json fields) =>
      _request('rules/$id', method: 'PATCH', data: fields);
  Future<void> deleteRule(String id) => _request('rules/$id', method: 'DELETE');

  // --- reminders (docs/dev/push-server-api.md § Reminders)
  Future<List<Json>> listReminders() => _list('reminders');
  Future<Json> createReminder(Json fields) =>
      _request('reminders', method: 'POST', data: fields, keepDetail: true);
  Future<Json> patchReminder(String id, Json fields) => _request(
    'reminders/$id',
    method: 'PATCH',
    data: fields,
    keepDetail: true,
  );
  Future<void> deleteReminder(String id) =>
      _request('reminders/$id', method: 'DELETE');

  Future<Json> listEvents({
    String? device,
    bool unread = false,
    String? cursor,
    int limit = 50,
  }) => _request(
    'events',
    query: {
      'device': ?device,
      'unread': unread,
      'cursor': ?cursor,
      'limit': limit,
    },
  );
  Future<Json> markRead(String eventId, {String? device}) => _request(
    'events/$eventId/read',
    method: 'POST',
    query: {'device': ?device},
  );
  Future<Json> markAllRead({String? device}) =>
      _request('events/read-all', method: 'POST', data: {'device': ?device});
}
