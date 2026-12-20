import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/server_account.dart';

/// Abstraction over the platform keystore so tests can use an in-memory implementation.
abstract class SecureKeyValue {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class PlatformSecureKeyValue implements SecureKeyValue {
  PlatformSecureKeyValue()
    : _storage = const FlutterSecureStorage(
        aOptions: AndroidOptions(),
        iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
      );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class MemorySecureKeyValue implements SecureKeyValue {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// Persists the list of Paperless instances and their secrets in the platform keystore.
/// Index key: `accounts`, active account id: `active_account`, secrets: `secrets.<id>`.
class AccountStore {
  AccountStore(this._kv);

  final SecureKeyValue _kv;

  static const _accountsKey = 'accounts';
  static const _activeKey = 'active_account';
  static String _secretsKey(String id) => 'secrets.$id';

  Future<List<ServerAccount>> accounts() async {
    final raw = await _kv.read(_accountsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      return ServerAccount.listFromJson(raw);
    } on FormatException {
      return [];
    }
  }

  Future<String?> activeId() => _kv.read(_activeKey);

  Future<void> setActive(String id) => _kv.write(_activeKey, id);

  Future<AccountSecrets?> secrets(String id) async {
    final raw = await _kv.read(_secretsKey(id));
    if (raw == null) return null;
    return AccountSecrets.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> save(ServerAccount account, {AccountSecrets? secrets}) async {
    final list = await accounts();
    final idx = list.indexWhere((a) => a.id == account.id);
    if (idx >= 0) {
      list[idx] = account;
    } else {
      list.add(account);
    }
    await _kv.write(_accountsKey, ServerAccount.listToJson(list));
    if (secrets != null) await _kv.write(_secretsKey(account.id), jsonEncode(secrets.toJson()));
  }

  Future<void> remove(String id) async {
    final list = await accounts()
      ..removeWhere((a) => a.id == id);
    await _kv.write(_accountsKey, ServerAccount.listToJson(list));
    await _kv.delete(_secretsKey(id));
    if (await activeId() == id) {
      if (list.isEmpty) {
        await _kv.delete(_activeKey);
      } else {
        await setActive(list.first.id);
      }
    }
  }

  /// Update secrets for an account (e.g. after editing custom headers).
  Future<void> updateSecrets(String id, AccountSecrets secrets) async {
    await _kv.write(_secretsKey(id), jsonEncode(secrets.toJson()));
  }
}
