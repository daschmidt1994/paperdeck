import 'dart:convert';

import '../../../core/accounts/account_store.dart';
import 'hosted_push_client.dart';

/// This app installation on the relay.
class HostedInstallation {
  const HostedInstallation(this.credentials, {required this.fcmToken, required this.locale});
  final HostedCredentials credentials;

  /// Last values the relay has seen, to `PATCH` only on changes.
  final String fcmToken, locale;
}

/// A local Paperless account that receives hosted push.
class HostedAccount {
  const HostedAccount({
    required this.instanceId,
    required this.username,
    this.enabled = true,
    this.quietHours,
    this.pendingSecret,
  });

  factory HostedAccount.fromJson(Map<String, dynamic> j) => HostedAccount(
    instanceId: j['instance'] as String,
    username: j['username'] as String,
    enabled: j['enabled'] != false,
    quietHours: QuietHours.fromJson(j['quiet']),
    pendingSecret: j['pending_secret'] as String?,
  );

  final String instanceId, username;
  final bool enabled;
  final QuietHours? quietHours;

  /// A rotated webhook secret that still has to be written into the Paperless workflow.
  final String? pendingSecret;

  Map<String, dynamic> toJson() => {
    'instance': instanceId,
    'username': username,
    'enabled': enabled,
    'quiet': quietHours?.toJson(),
    'pending_secret': ?pendingSecret,
  };
}

/// Hosted push state in the platform keystore. It is kept apart from `AccountStore` on purpose: entries of removed
/// accounts survive until the relay subscription has been deleted (also when that happens offline).
class HostedStore {
  HostedStore(this._kv);
  final SecureKeyValue _kv;

  static const _installationKey = 'hosted.installation';
  static const _accountsKey = 'hosted.accounts';
  static const _lastSeenKey = 'hosted.last_seen';

  /// Last successful keep-alive call.
  Future<DateTime?> lastSeen() async => DateTime.tryParse(await _kv.read(_lastSeenKey) ?? '');

  Future<void> saveLastSeen(DateTime at) => _kv.write(_lastSeenKey, at.toUtc().toIso8601String());

  Future<HostedInstallation?> installation() async {
    final raw = await _kv.read(_installationKey);
    if (raw == null) return null;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    return HostedInstallation(
      HostedCredentials(j['id'] as String, j['secret'] as String),
      fcmToken: j['fcm'] as String? ?? '',
      locale: j['locale'] as String? ?? '',
    );
  }

  Future<void> saveInstallation(HostedInstallation i) => _kv.write(
    _installationKey,
    jsonEncode({'id': i.credentials.id, 'secret': i.credentials.secret, 'fcm': i.fcmToken, 'locale': i.locale}),
  );

  Future<void> clearInstallation() => _kv.delete(_installationKey);

  Future<Map<String, HostedAccount>> accounts() async {
    final raw = await _kv.read(_accountsKey);
    if (raw == null) return {};
    return {
      for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries)
        e.key: HostedAccount.fromJson(e.value as Map<String, dynamic>),
    };
  }

  Future<HostedAccount?> account(String id) async => (await accounts())[id];

  Future<void> saveAccount(String id, HostedAccount account) async {
    final all = await accounts();
    all[id] = account;
    await _write(all);
  }

  Future<void> removeAccount(String id) async {
    final all = await accounts();
    if (all.remove(id) != null) await _write(all);
  }

  Future<void> _write(Map<String, HostedAccount> all) =>
      _kv.write(_accountsKey, jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}));
}
