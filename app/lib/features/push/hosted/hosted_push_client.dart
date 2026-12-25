import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

/// Device credentials issued once by `POST /v1/installations`.
class HostedCredentials {
  const HostedCredentials(this.id, this.secret);
  final String id, secret;
}

class HostedInstance {
  const HostedInstance({required this.id, required this.webhookSecret, required this.webhookUrl});
  final String id, webhookSecret, webhookUrl;
}

/// Window in which the relay postpones reminders, in the zone [tz].
class QuietHours {
  const QuietHours({required this.start, required this.end, required this.tz});
  final String start, end, tz;

  static QuietHours? fromJson(Object? v) => v is Map
      ? QuietHours(start: v['start'] as String, end: v['end'] as String, tz: v['tz'] as String)
      : null;

  Map<String, dynamic> toJson() => {'start': start, 'end': end, 'tz': tz};
}

/// One entry of the reminder set. Only the key, the time and the document number leave the device.
class HostedReminder {
  const HostedReminder({required this.key, required this.fireAt, this.docId, this.firedAt});

  factory HostedReminder.fromJson(Map<String, dynamic> j) => HostedReminder(
    key: j['key'] as String,
    fireAt: DateTime.parse(j['fire_at'] as String).toUtc(),
    docId: (j['doc_id'] as num?)?.toInt(),
    firedAt: j['fired_at'] is String ? DateTime.parse(j['fired_at'] as String).toUtc() : null,
  );

  final String key;
  final DateTime fireAt;
  final int? docId;
  final DateTime? firedAt;

  Map<String, dynamic> toJson() => {
    'key': key,
    // RFC 3339 without fractions.
    'fire_at': '${fireAt.toUtc().toIso8601String().split('.').first.replaceFirst('Z', '')}Z',
    'doc_id': ?docId,
  };
}

/// Typed client of the hosted relay. [ApiException.message] holds the contract's error code (`detail`) only,
/// so no request data can end up in an error text.
class HostedPushClient {
  HostedPushClient({required String baseUrl, HostedCredentials? credentials, Dio? dio}) : _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = '${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/v1/'
      ..followRedirects = false
      ..connectTimeout = const Duration(seconds: 12)
      ..receiveTimeout = const Duration(seconds: 30);
    if (credentials != null) {
      _dio.options.headers['Authorization'] = 'Bearer ${credentials.id}.${credentials.secret}';
    }
  }

  final Dio _dio;
  void close() => _dio.close();

  Future<T> _request<T>(String method, String path, [Object? data]) async {
    try {
      final response = await _dio.request<dynamic>(
        path,
        data: data,
        options: Options(method: method),
      );
      return response.data as T;
    } on DioException catch (e) {
      final body = e.response?.data;
      final detail = body is Map && body['detail'] is String ? body['detail'] as String : null;
      final status = e.response?.statusCode;
      throw ApiException(
        switch (status) {
          400 || 409 || 413 || 422 || 429 => ApiErrorKind.validation,
          _ => ApiException.from(e).kind,
        },
        statusCode: status,
        message: detail != null && RegExp(r'^[a-z_]{1,40}$').hasMatch(detail) ? detail : null,
      );
    }
  }

  // ------------------------------------------------------------ installations

  Future<String> challenge() async =>
      (await _request<Map<String, dynamic>>('POST', 'installations/challenge'))['nonce'] as String;

  Future<HostedCredentials> register({
    required String nonce,
    required String? integrityToken,
    required String platform,
    required String fcmToken,
    required String locale,
  }) async {
    final j = await _request<Map<String, dynamic>>('POST', 'installations', {
      'nonce': nonce,
      'integrity_token': integrityToken,
      'platform': platform,
      'fcm_token': fcmToken,
      'locale': locale,
    });
    return HostedCredentials(j['installation_id'] as String, j['installation_secret'] as String);
  }

  Future<Map<String, dynamic>> me() => _request('GET', 'installations/me');

  Future<Map<String, dynamic>> patchMe({String? fcmToken, String? locale}) =>
      _request('PATCH', 'installations/me', {'fcm_token': ?fcmToken, 'locale': ?locale});

  Future<void> deleteMe() => _request<dynamic>('DELETE', 'installations/me');

  // ------------------------------------------------------------ instances

  Future<HostedInstance> createInstance() async {
    final j = await _request<Map<String, dynamic>>('POST', 'instances', <String, dynamic>{});
    return HostedInstance(
      id: j['instance_id'] as String,
      webhookSecret: j['webhook_secret'] as String,
      webhookUrl: j['webhook_url'] as String,
    );
  }

  static String _instance(String id, String rest) => 'instances/${Uri.encodeComponent(id)}/$rest';

  Future<void> join(String id, String webhookSecret) =>
      _request<dynamic>('POST', _instance(id, 'join'), {'webhook_secret': webhookSecret});

  Future<String> rotateSecret(String id) async =>
      (await _request<Map<String, dynamic>>('POST', _instance(id, 'rotate-secret')))['webhook_secret'] as String;

  Future<void> putSubscription(String id, {required String username, required bool enabled, QuietHours? quietHours}) =>
      _request<dynamic>('PUT', _instance(id, 'subscription'), {
        'username': username,
        'enabled': enabled,
        'quiet_hours': quietHours?.toJson(),
      });

  Future<void> deleteSubscription(String id) => _request<dynamic>('DELETE', _instance(id, 'subscription'));

  Future<void> test(String id) => _request<dynamic>('POST', _instance(id, 'test'));

  // ------------------------------------------------------------ reminders

  /// Replaces the full reminder set of this installation for the instance; returns the pending count.
  Future<int> putReminders(String id, List<HostedReminder> reminders) async {
    final j = await _request<Map<String, dynamic>>('PUT', _instance(id, 'reminders'), {
      'reminders': [for (final r in reminders) r.toJson()],
    });
    return (j['pending'] as num).toInt();
  }

  Future<List<HostedReminder>> reminders(String id) async {
    final j = await _request<Map<String, dynamic>>('GET', _instance(id, 'reminders'));
    return [for (final r in j['reminders'] as List) HostedReminder.fromJson(r as Map<String, dynamic>)];
  }
}
