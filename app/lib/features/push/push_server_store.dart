import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/account_store.dart';
import 'push_server_client.dart';

class PushServerConnection {
  const PushServerConnection({
    required this.url,
    required this.apiToken,
    this.instanceId,
    this.deviceId,
    this.transport,
    this.vapid,
  });
  final String url, apiToken;
  final String? instanceId, deviceId, transport, vapid;

  PushServerClient client() => PushServerClient(baseUrl: url, token: apiToken);
  PushServerConnection registered(
    String instance,
    String device,
    String via,
    String? publicKey,
  ) => PushServerConnection(
    url: url,
    apiToken: apiToken,
    instanceId: instance,
    deviceId: device,
    transport: via,
    vapid: publicKey,
  );
}

class PushServerStore {
  PushServerStore(this._kv);
  final SecureKeyValue _kv;

  Future<PushServerConnection?> load(String accountId) async {
    final raw = await _kv.read('push.$accountId');
    if (raw == null) return null;
    final j = jsonDecode(raw) as Json;
    return PushServerConnection(
      url: j['url'],
      apiToken: j['token'],
      instanceId: j['instance'],
      deviceId: j['device'],
      transport: j['transport'],
      vapid: j['vapid'],
    );
  }

  Future<void> save(String accountId, PushServerConnection c) => _kv.write(
    'push.$accountId',
    jsonEncode({
      'url': c.url,
      'token': c.apiToken,
      'instance': c.instanceId,
      'device': c.deviceId,
      'transport': c.transport,
      'vapid': c.vapid,
    }),
  );
  Future<void> clear(String accountId) => _kv.delete('push.$accountId');
}

/// Creates the client for a paired connection; tests override it with a fake HTTP adapter.
final pushClientFactoryProvider = Provider<PushServerClient Function(PushServerConnection)>(
  (_) =>
      (c) => c.client(),
);
