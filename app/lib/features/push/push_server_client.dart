/// Typed Dio client for the push server REST API.
/// All endpoints are read from [docs/dev/push-server-api.md] (the canonical source of truth).

import 'package:dio/dio.dart';

final class PushServerClient {
  final Dio _dio;
  final String baseUrl;

  PushServerClient({required Dio dio, required this.baseUrl})
    : _dio = dio..options.baseUrl = baseUrl;

  /// Auth header helper – called before each request via an interceptor in production code.
  void setAuth(String token) => _dio.options.headers['Authorization'] = 'Bearer $token';
  void clearAuth() => _dio.options.headers.remove('Authorization');

  // ── status / me / vapid ──────────────────────────────────────────────

  Future<Map<String, dynamic>> status() async {
    final r = await _dio.get('/api/v1/status');
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> me() async {
    final r = await _dio.get('/api/v1/me');
    return r.data as Map<String, dynamic>;
  }

  Future<String> vapidPublicKey() async {
    final r = await _dio.get('/api/v1/vapid');
    return (r.data as Map<String, dynamic>)['public_key'] as String;
  }

  // ── instances ────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> listInstances() async {
    final r = await _dio.get('/api/v1/instances');
    return List<Map<String, dynamic>>.from(r.data);
  }

  Future<Map<String, dynamic>> createInstance({
    required String name, required String baseUrl, required String token,
    Map<String, String>? headers, String? caPem, bool verifyTls = true, int? pollInterval,
  }) async {
    final r = await _dio.post('/api/v1/instances', data: {
      'name': name, 'base_url': baseUrl, 'token': token,
      if (headers != null) 'headers': headers,
      if (caPem != null) 'ca_pem': caPem,
      'verify_tls': verifyTls,
      if (pollInterval != null) 'poll_interval': pollInterval,
    });
    return r.data as Map<String, dynamic>;
  }

  Future<void> deleteInstance(String id) async =>
      _dio.delete('/api/v1/instances/$id');

  Future<void> testInstance(String instanceId) async {
    final r = await _dio.post('/api/v1/instances/$instanceId/test');
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> setupWorkflow(String instanceId, {bool rotateSecret = false}) async {
    final r = await _dio.post(
      '/api/v1/instances/$instanceId/paperless-workflow',
      data: {'rotate_secret': rotateSecret},
    );
    return r.data as Map<String, dynamic>;
  }

  // ── devices ──────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> listDevices() async {
    final r = await _dio.get('/api/v1/devices');
    return List<Map<String, dynamic>>.from(r.data);
  }

  /// Register a device with the server. Returns the created device object.
  Future<Map<String, dynamic>> registerDevice({
    required String name,
    String platform = 'android',
    required String transport,  // unifiedpush | ntfy | apns | fcm
    String? endpoint,           // UnifiedPush endpoint, FCM registration token, or ntfy topic
    String? p256dh,             // UnifiedPush pubKeySet.pubKey
    String? auth,               // UnifiedPush pubKeySet.auth
    String? ntfyServer,
    String? ntfyTopic,
    String? ntfyToken,
    String? apnsToken,          // APNs device token (hex)
    String? apnsEnvironment,    // sandbox | production (apns only)
    String? fcmServiceAccount,  // JSON service account (fcm only)
    List<String>? instanceIds,
    String privacy = 'minimal',
    String? quietStart,
    String? quietEnd,
    String quietTz = 'UTC',
    bool enabled = true,
  }) async {
    final data = <String, dynamic>{
      'name': name,
      'platform': platform,
      'transport': transport,
      if (endpoint != null) 'endpoint': endpoint,
      if (p256dh != null) 'p256dh': p256dh,
      if (auth != null) 'auth': auth,
      if (ntfyServer != null) 'ntfy_server': ntfyServer,
      if (ntfyTopic != null) 'ntfy_topic': ntfyTopic,
      if (ntfyToken != null) 'ntfy_token': ntfyToken,
      if (apnsToken != null) 'apns_token': apnsToken,
      if (apnsEnvironment != null) 'apns_environment': apnsEnvironment,
      if (fcmServiceAccount != null) 'fcm_service_account': fcmServiceAccount,
      if (instanceIds != null && instanceIds.isNotEmpty) 'instance_ids': instanceIds,
      'privacy': privacy,
      if (quietStart != null) 'quiet_start': quietStart,
      if (quietEnd != null) 'quiet_end': quietEnd,
      'quiet_tz': quietTz,
      'enabled': enabled,
    };
    final r = await _dio.post('/api/v1/devices', data: data);
    return r.data as Map<String, dynamic>;
  }

  Future<void> patchDevice(String id, Map<String, dynamic> fields) async =>
      _dio.patch('/api/v1/devices/$id', data: fields);

  Future<void> deleteDevice(String id) async =>
      _dio.delete('/api/v1/devices/$id');

  Future<Map<String, dynamic>> testDevice(String deviceId) async {
    final r = await _dio.post('/api/v1/devices/$deviceId/test');
    return r.data as Map<String, dynamic>;
  }

  // ── rules ────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> listRules() async {
    final r = await _dio.get('/api/v1/rules');
    return List<Map<String, dynamic>>.from(r.data);
  }

  Future<Map<String, dynamic>> createRule({
    required String name,
    String? instanceId,
    List<String>? eventTypes,
    Map<String, dynamic>? conditions,
    String priority = 'default',
    String? channel_id,
    bool bypassQuietHours = false,
  }) async {
    final r = await _dio.post('/api/v1/rules', data: {
      'name': name,
      if (instanceId != null) 'instance_id': instanceId,
      if (eventTypes != null && eventTypes.isNotEmpty) 'event_types': eventTypes,
      if (conditions != null) 'conditions': conditions,
      'priority': priority,
      if (channel_id != null) 'channel_id': channel_id,
      'bypass_quiet_hours': bypassQuietHours,
    });
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> patchRule(String id, Map<String, dynamic> fields) async =>
      _dio.patch('/api/v1/rules/$id', data: fields);

  Future<void> deleteRule(String id) async => _dio.delete('/api/v1/rules/$id');

  // ── events (history) ─────────────────────────────────────────────────

  Future<Map<String, dynamic>> listEvents({
    String? device,
    bool? unread,
    String? cursor,
    int limit = 50,
  }) async {
    final query = <String, dynamic>{};
    if (device != null) query['device'] = device;
    if (unread != null) query['unread'] = unread;
    if (cursor != null) query['cursor'] = cursor;
    query['limit'] = limit.clamp(1, 200);
    final r = await _dio.get('/api/v1/events', queryParameters: query);
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> markRead(String eventId, {String? device}) async {
    final query = device != null ? {'device': device} : null;
    final r = await _dio.post('/api/v1/events/$eventId/read', queryParameters: query);
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> markAllRead({String? device}) async {
    final body = device != null ? {'device': device} : null;
    final r = await _dio.post('/api/v1/events/read-all', data: body);
    return r.data as Map<String, dynamic>;
  }
}
