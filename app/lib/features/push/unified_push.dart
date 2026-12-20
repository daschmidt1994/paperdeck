import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:unifiedpush_android/unifiedpush_android.dart';
import 'package:unifiedpush_platform_interface/unifiedpush_platform_interface.dart';

import 'push_server_client.dart';

/// Android has a single distributor, with a separate instance for each account.
abstract final class UnifiedPush {
  static UnifiedPushPlatform get _plugin => UnifiedPushPlatform.instance;
  static final _pending = <String, Completer<Json>>{};

  static Future<void> initialize({
    required Future<void> Function(Json, String) onMessage,
    required Future<void> Function(Json, String) onRefresh,
  }) async {
    if (!Platform.isAndroid) return;
    UnifiedPushAndroid.registerWith();
    void failed(String account) {
      _pending
          .remove(account)
          ?.completeError(StateError('UnifiedPush registration failed'));
    }

    await _plugin.initializeCallback(
      onRegistrationFailed: (_, id) => failed(id),
      onUnregistered: failed,
      onNewEndpoint: (endpoint, id) {
        final keys = endpoint.pubKeySet;
        if (keys == null) return failed(id);
        final data = {
          'endpoint': endpoint.url,
          'p256dh': keys.pubKey,
          'auth': keys.auth,
        };
        final waiting = _pending.remove(id);
        if (waiting != null) {
          waiting.complete(data);
        } else {
          unawaited(onRefresh(data, id));
        }
      },
      onMessage: (message, id) {
        if (!message.decrypted) return;
        try {
          final data = jsonDecode(utf8.decode(message.content));
          if (data is Json) unawaited(onMessage(data, id));
        } on FormatException {
          // Ignore malformed messages without logging the payload.
        }
      },
    );
    await _plugin.initializeOnTempUnavailable(failed);
  }

  static Future<List<String>> distributors() => _plugin.getDistributors([]);
  static Future<String?> current() => _plugin.getDistributor();
  static Future<void> unregister(String id) => _plugin.unregister(id);
  static Future<void> renew(String id, String vapid) =>
      _plugin.register(id, [], null, vapid);

  static Future<Json> register(
    String id,
    String distributor,
    String vapid,
  ) async {
    await _plugin.saveDistributor(distributor);
    final endpoint = Completer<Json>();
    _pending[id] = endpoint;
    try {
      final results = await Future.wait<dynamic>([
        endpoint.future,
        renew(id, vapid),
      ], eagerError: true).timeout(const Duration(seconds: 45));
      return results.first as Json;
    } finally {
      _pending.remove(id);
    }
  }
}
