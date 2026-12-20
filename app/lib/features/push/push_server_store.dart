/// Persists push-server connection credentials per Paperless account.
/// Stores URL + API token in secure storage using keys like `push.<accountId>`.

import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../accounts/account_store.dart';

/// Connection details for a single push server.
class PushServerConnection {
  final String url;       // e.g. https://push.example.com
  final String apiToken;  // bearer token shown once at creation

  const PushServerConnection({required this.url, required this.apiToken});

  Map<String, dynamic> toJson() => {'url': url, 'token': apiToken};
  static PushServerConnection fromJson(Map<String, dynamic> json) =>
      PushServerConnection(url: json['url'] as String, apiToken: json['token'] as String);

  factory PushServerConnection.fromJsonString(String s) =>
      fromJson(jsonDecode(s) as Map<String, dynamic>);
  String toJsonString() => jsonEncode(toJson());

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is PushServerConnection && url == other.url && apiToken == other.apiToken;
  @override
  int get hashCode => Object.hash(url, apiToken);
}

/// Thin wrapper that reads/writes push connections from secure storage.
/// Key pattern: `push.<accountId>` → stores [PushServerConnection].
class PushServerStore {
  PushServerStore(this._kv);

  final SecureKeyValue _kv;

  static String keyForAccount(String accountId) => 'push.$accountId';

  Future<PushServerConnection?> load(String accountId) async {
    final raw = await _kv.read(keyForAccount(accountId));
    if (raw == null) return null;
    try {
      return PushServerConnection.fromJsonString(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String accountId, PushServerConnection conn) =>
      _kv.write(keyForAccount(accountId), conn.toJsonString());

  Future<void> clear(String accountId) => _kv.delete(keyForAccount(accountId));
}
