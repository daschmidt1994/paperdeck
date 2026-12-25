import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/accounts/session.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/api/paperless_client.dart';
import '../../../core/api/server_account.dart';
import 'hosted_config.dart';
import 'hosted_platform.dart';
import 'hosted_push_client.dart';
import 'hosted_store.dart';
import 'hosted_workflow.dart';

/// Creates relay clients; tests replace the HTTP adapter.
final hostedClientFactoryProvider = Provider<HostedPushClient Function(HostedCredentials?)>((ref) {
  final url = ref.watch(hostedConfigProvider).url;
  return (credentials) => HostedPushClient(baseUrl: url, credentials: credentials);
});

final hostedStoreProvider = Provider<HostedStore>((ref) => HostedStore(ref.watch(secureKeyValueProvider)));

/// Hosted push state of the active account; null when it does not use "Paperdeck Push".
final hostedAccountProvider = FutureProvider<HostedAccount?>((ref) async {
  if (!ref.watch(hostedConfigProvider).available) return null;
  final account = ref.watch(activeAccountProvider);
  return ref.watch(hostedStoreProvider).account(account.id);
});

enum HostedProblem {
  oldServer,
  noViewWorkflow,
  noAddWorkflow,
  noChangeWorkflow,
  noUsername,
  duplicateAccount,
  notificationsDenied,
  integrity,
  fcm,
  testTimeout,
}

class HostedException implements Exception {
  const HostedException(this.problem);
  final HostedProblem problem;
  @override
  String toString() => 'HostedException(${problem.name})';
}

/// Oldest API version of Paperless-ngx 3.0.
const hostedMinApiVersion = 10;

/// Lifecycle of the hosted mode: registration, joining or creating the instance and managing accounts.
class HostedManager {
  HostedManager(this._ref);
  final Ref _ref;

  HostedStore get _store => _ref.read(hostedStoreProvider);
  HostedPlatform get _platform => _ref.read(hostedPlatformProvider);
  HostedConfig get _config => _ref.read(hostedConfigProvider);

  Future<T> _withRelay<T>(Future<T> Function(HostedPushClient api) body) async {
    final installation = await _store.installation();
    if (installation == null) throw ApiException(ApiErrorKind.unauthorized);
    final api = _ref.read(hostedClientFactoryProvider)(installation.credentials);
    try {
      return await body(api);
    } finally {
      api.close();
    }
  }

  Future<T> _withPaperless<T>(String accountId, Future<T> Function(PaperlessClient client) body) async {
    final account = (await _ref.read(accountStoreProvider).accounts()).where((a) => a.id == accountId).firstOrNull;
    final client = account == null ? null : await _ref.read(accountClientProvider)(account);
    if (client == null) throw ApiException(ApiErrorKind.unauthorized);
    try {
      return await body(client);
    } finally {
      client.close();
    }
  }

  /// Ignores "already gone" answers of delete calls.
  static Future<void> _gone(Future<void> call) async {
    try {
      await call;
    } on ApiException catch (e) {
      if (e.statusCode != 401 && e.statusCode != 404) rethrow;
    }
  }

  // ------------------------------------------------------------ setup steps

  /// Checks server version and workflow permissions; returns the Paperless username.
  Future<String> checkRequirements(PaperlessClient client, ServerAccount account) async {
    if (await client.serverApiVersion() < hostedMinApiVersion) {
      throw const HostedException(HostedProblem.oldServer);
    }
    final user = await client.userPermissions();
    final username = user.username.isNotEmpty ? user.username : account.username;
    if (username.isEmpty) throw const HostedException(HostedProblem.noUsername);
    final may = user.permissions;
    if (may != null && !may.contains('view_workflow')) {
      throw const HostedException(HostedProblem.noViewWorkflow);
    }
    final existing = findRelayWorkflow(await _workflows(client), _config.url);
    if (existing == null && may != null && !may.contains('add_workflow')) {
      throw const HostedException(HostedProblem.noAddWorkflow);
    }
    return username;
  }

  Future<List<Map<String, dynamic>>> _workflows(PaperlessClient client) =>
      _mapForbidden(client.workflows(), HostedProblem.noViewWorkflow);

  static Future<T> _mapForbidden<T>(Future<T> call, HostedProblem problem) async {
    try {
      return await call;
    } on ApiException catch (e) {
      if (e.kind == ApiErrorKind.forbidden) throw HostedException(problem);
      rethrow;
    }
  }

  Future<void> requestPermission() async {
    if (!await _platform.requestPermission()) throw const HostedException(HostedProblem.notificationsDenied);
  }

  Future<String> _fcmToken() async {
    try {
      return await _platform.fcmToken();
    } catch (_) {
      throw const HostedException(HostedProblem.fcm);
    }
  }

  /// Registers this installation unless the relay still knows it.
  Future<void> register() async {
    final locale = _ref.read(hostedLocaleProvider);
    if (await _store.installation() != null) {
      try {
        final token = await _fcmToken();
        await _withRelay((api) => api.patchMe(fcmToken: token, locale: locale));
        final current = (await _store.installation())!;
        await _store.saveInstallation(HostedInstallation(current.credentials, fcmToken: token, locale: locale));
        return;
      } on ApiException catch (e) {
        if (e.statusCode != 401) rethrow;
        // Purged by the relay: its subscriptions are gone too.
        await _store.clearInstallation();
        for (final id in (await _store.accounts()).keys) {
          await _store.removeAccount(id);
        }
      }
    }
    final api = _ref.read(hostedClientFactoryProvider)(null);
    try {
      final token = await _fcmToken();
      final nonce = await api.challenge();
      final String? integrity;
      try {
        integrity = await _platform.integrityToken(nonce, _config.cloudProject);
      } catch (_) {
        throw const HostedException(HostedProblem.integrity);
      }
      final credentials = await api.register(
        nonce: nonce,
        integrityToken: integrity,
        platform: Platform.isIOS ? 'ios' : 'android',
        fcmToken: token,
        locale: locale,
      );
      await _store.saveInstallation(HostedInstallation(credentials, fcmToken: token, locale: locale));
    } finally {
      api.close();
    }
  }

  /// Joins the instance of an existing relay workflow, else creates instance and workflow.
  /// Returns the instance id.
  Future<String> connectInstance(PaperlessClient client, String accountId) async {
    final workflows = await _workflows(client);
    final permissions = (await client.userPermissions()).permissions;
    final found = findRelayWorkflow(workflows, _config.url);

    void requireChange() {
      if (permissions != null && !permissions.contains('change_workflow')) {
        throw const HostedException(HostedProblem.noChangeWorkflow);
      }
    }

    if (found != null) {
      await _checkDuplicate(found.instanceId, accountId);
      var joined = false;
      if (found.secret != null) {
        try {
          await _withRelay((api) => api.join(found.instanceId, found.secret!));
          joined = true;
        } on ApiException catch (e) {
          // Wrong secret or deleted instance: the workflow no longer delivers for anyone, so it is repaired.
          if (e.statusCode != 401 && e.statusCode != 404) rethrow;
          // A rejected device (401) must not be mistaken for a stale workflow.
          await _withRelay((api) => api.me());
        }
      }
      if (joined) {
        if (!found.enabled) {
          requireChange();
          await _mapForbidden(client.updateWorkflow(found.id, {'enabled': true}), HostedProblem.noChangeWorkflow);
        }
        return found.instanceId;
      }
      requireChange();
      final instance = await _withRelay((api) => api.createInstance());
      await _mapForbidden(
        client.updateWorkflow(found.id, {
          'enabled': true,
          'actions': found.actionsWith(instance.webhookUrl, instance.webhookSecret),
        }),
        HostedProblem.noChangeWorkflow,
      );
      return instance.id;
    }

    if (permissions != null && !permissions.contains('add_workflow')) {
      throw const HostedException(HostedProblem.noAddWorkflow);
    }
    final instance = await _withRelay((api) => api.createInstance());
    var order = 0;
    for (final w in workflows) {
      final other = (w['order'] as num?)?.toInt() ?? 0;
      if (other >= order) order = other + 1;
    }
    await _mapForbidden(
      client.createWorkflow(hostedWorkflowBody(
        instance.webhookUrl,
        instance.webhookSecret,
        order: order,
        name: freeWorkflowName(workflows),
      )),
      HostedProblem.noAddWorkflow,
    );
    return instance.id;
  }

  /// The relay keeps one username per installation and instance.
  Future<void> _checkDuplicate(String instanceId, String accountId) async {
    final local = {for (final a in await _ref.read(accountStoreProvider).accounts()) a.id};
    for (final e in (await _store.accounts()).entries) {
      if (e.key != accountId && e.value.instanceId == instanceId && local.contains(e.key)) {
        throw const HostedException(HostedProblem.duplicateAccount);
      }
    }
  }

  Future<void> subscribe(String accountId, String instanceId, String username) async {
    final previous = await _store.account(accountId);
    if (previous != null && previous.instanceId != instanceId) {
      await _gone(_withRelay((api) => api.deleteSubscription(previous.instanceId)));
    }
    await _withRelay(
      (api) => api.putSubscription(instanceId, username: username, enabled: true, quietHours: previous?.quietHours),
    );
    await _store.saveAccount(
      accountId,
      HostedAccount(instanceId: instanceId, username: username, quietHours: previous?.quietHours),
    );
    _ref.invalidate(hostedAccountProvider);
  }

  Future<void> sendTest(String instanceId) async {
    try {
      await _withRelay((api) => api.test(instanceId));
    } on ApiException catch (e) {
      if (e.message != 'token_gone') rethrow;
      // FCM rejected the token the relay has: send the current one again (clears the flag), then retry.
      await refreshInstallation(force: true);
      await _withRelay((api) => api.test(instanceId));
    }
  }

  // ------------------------------------------------------------ management

  Future<HostedAccount> _account(String accountId) async =>
      await _store.account(accountId) ?? (throw StateError('Account does not use hosted push'));

  /// Fails with 401 when the relay no longer knows this installation.
  Future<void> verify() => _withRelay((api) => api.me());

  Future<void> update(String accountId, {required bool enabled, required QuietHours? quietHours}) async {
    final a = await _account(accountId);
    await _withRelay(
      (api) => api.putSubscription(a.instanceId, username: a.username, enabled: enabled, quietHours: quietHours),
    );
    await _store.saveAccount(
      accountId,
      HostedAccount(
        instanceId: a.instanceId,
        username: a.username,
        enabled: enabled,
        quietHours: quietHours,
        pendingSecret: a.pendingSecret,
      ),
    );
    _ref.invalidate(hostedAccountProvider);
  }

  /// Removes push for one account. [removeWorkflow] also stops it for every other device of this Paperless server.
  Future<void> remove(String accountId, {bool removeWorkflow = false}) async {
    final a = await _account(accountId);
    if (removeWorkflow) {
      await _withPaperless(accountId, (client) async {
        final found = findRelayWorkflow(await _workflows(client), _config.url, instanceId: a.instanceId);
        if (found == null) return;
        await _mapForbidden(
          found.otherActions.isEmpty
              ? client.deleteWorkflow(found.id)
              : client.updateWorkflow(found.id, {'actions': found.otherActions}),
          HostedProblem.noChangeWorkflow,
        );
      });
    }
    await _forget(accountId, a);
    _ref.invalidate(hostedAccountProvider);
  }

  Future<void> _forget(String accountId, HostedAccount a) async {
    final others = (await _store.accounts())..remove(accountId);
    if (await _store.installation() != null) {
      if (others.values.every((o) => o.instanceId != a.instanceId)) {
        await _gone(_withRelay((api) => api.deleteSubscription(a.instanceId)));
      }
      // The last account: remove the push token from the relay as well.
      if (others.isEmpty) {
        await _gone(_withRelay((api) => api.deleteMe()));
        await _store.clearInstallation();
      }
    }
    await _store.removeAccount(accountId);
  }

  /// Unsubscribes accounts that were logged out. Failures (offline) are retried on the next run.
  Future<void> reconcile() async {
    final local = {for (final a in await _ref.read(accountStoreProvider).accounts()) a.id};
    for (final e in (await _store.accounts()).entries) {
      if (local.contains(e.key)) continue;
      try {
        await _forget(e.key, e.value);
      } on ApiException {
        continue;
      }
    }
  }

  /// Creates a new webhook secret and writes it into the workflow.
  Future<void> rotateSecret(String accountId) async {
    final a = await _account(accountId);
    // Check access first: rotating without being able to update the workflow would stop all notifications.
    await _withPaperless(accountId, (client) async {
      final permissions = (await client.userPermissions()).permissions;
      if (permissions != null && !permissions.contains('change_workflow')) {
        throw const HostedException(HostedProblem.noChangeWorkflow);
      }
      if (findRelayWorkflow(await _workflows(client), _config.url, instanceId: a.instanceId) == null) {
        throw ApiException(ApiErrorKind.notFound);
      }
    });
    final secret = await _withRelay((api) => api.rotateSecret(a.instanceId));
    await _savePending(accountId, a, secret);
    await applyPendingSecret(accountId);
  }

  Future<void> applyPendingSecret(String accountId) async {
    final a = await _account(accountId);
    final secret = a.pendingSecret;
    if (secret == null) return;
    await _withPaperless(accountId, (client) async {
      final found = findRelayWorkflow(await _workflows(client), _config.url, instanceId: a.instanceId);
      if (found == null) throw ApiException(ApiErrorKind.notFound);
      await _mapForbidden(
        client.updateWorkflow(found.id, {'actions': found.actionsWith(found.url, secret)}),
        HostedProblem.noChangeWorkflow,
      );
    });
    await _savePending(accountId, a, null);
  }

  Future<void> _savePending(String accountId, HostedAccount a, String? secret) async {
    await _store.saveAccount(
      accountId,
      HostedAccount(
        instanceId: a.instanceId,
        username: a.username,
        enabled: a.enabled,
        quietHours: a.quietHours,
        pendingSecret: secret,
      ),
    );
    _ref.invalidate(hostedAccountProvider);
  }

  /// Sends a rotated FCM token or a changed language to the relay.
  Future<void> refreshInstallation({String? fcmToken, bool force = false}) async {
    final current = await _store.installation();
    if (current == null) return;
    final token = fcmToken ?? await _platform.fcmToken();
    final locale = _ref.read(hostedLocaleProvider);
    if (!force && token == current.fcmToken && locale == current.locale) return;
    await _withRelay((api) => api.patchMe(fcmToken: token, locale: locale));
    await _store.saveInstallation(HostedInstallation(current.credentials, fcmToken: token, locale: locale));
  }
}

final hostedManagerProvider = Provider<HostedManager>(HostedManager.new);
