import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:paperdeck/core/accounts/account_store.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/push/hosted/hosted_config.dart';
import 'package:paperdeck/features/push/hosted/hosted_manager.dart';
import 'package:paperdeck/features/push/hosted/hosted_platform.dart';
import 'package:paperdeck/features/push/hosted/hosted_push_client.dart';
import 'package:paperdeck/features/push/hosted/hosted_setup.dart';
import 'package:paperdeck/features/push/hosted/hosted_store.dart';
import 'package:paperdeck/features/reminders/hosted_reminder_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../helpers/fake_adapter.dart';

const relayUrl = 'https://relay.example.com';
const account = ServerAccount(id: 'a1', baseUrl: 'https://paperless.example.com', username: 'daniel');

class FakePlatform implements HostedPlatform {
  bool permission = true;
  final nonces = <String>[];
  String token = 'fcm-1';

  @override
  Future<String?> integrityToken(String nonce, int cloudProject) async {
    nonces.add('$nonce/$cloudProject');
    return 'integrity';
  }

  @override
  Future<bool> requestPermission() async => permission;

  @override
  Future<String> fcmToken() async => token;
}

/// An in-memory Paperless server and relay behind the real clients.
class Harness {
  Harness._();

  final paperless = FakeAdapter(), relay = FakeAdapter();
  final kv = MemorySecureKeyValue();
  final platform = FakePlatform();
  late final CacheDb db;
  late final ProviderContainer container;

  /// Mutable server state.
  String apiVersion = '10';
  List<String> permissions = ['view_workflow', 'add_workflow', 'change_workflow', 'delete_workflow'];
  final workflows = <Map<String, dynamic>>[];

  HostedStore get store => container.read(hostedStoreProvider);

  static Future<Harness> create({DateTime? now, Duration testTimeout = const Duration(seconds: 45)}) async {
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    final h = Harness._();
    h.db = await CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
    await AccountStore(h.kv).save(account, secrets: const AccountSecrets(token: 'paperless-token'));
    h._routes();
    PaperlessClient paperlessClient() => PaperlessClient(
      baseUrl: account.baseUrl,
      token: 'paperless-token',
      dio: fakeDio(h.paperless),
    );
    h.container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        cacheDbProvider.overrideWithValue(h.db),
        secureKeyValueProvider.overrideWithValue(h.kv),
        activeAccountProvider.overrideWithValue(account),
        clientProvider.overrideWithValue(paperlessClient()),
        accountClientProvider.overrideWithValue((_) async => paperlessClient()),
        hostedConfigProvider.overrideWithValue(const HostedConfig(url: relayUrl, cloudProject: 42, available: true)),
        hostedPlatformProvider.overrideWithValue(h.platform),
        hostedLocaleProvider.overrideWithValue('en'),
        hostedTestTimeoutProvider.overrideWithValue(testTimeout),
        hostedClientFactoryProvider.overrideWithValue(
          (credentials) => HostedPushClient(baseUrl: relayUrl, credentials: credentials, dio: fakeDio(h.relay)),
        ),
        if (now != null) hostedClockProvider.overrideWithValue(() => now),
      ],
    );
    return h;
  }

  Future<void> dispose() async {
    container.dispose();
    await db.close();
  }

  /// Marks the account as already set up.
  Future<void> subscribed([String instance = 'inst-1']) async {
    await store.saveInstallation(
      const HostedInstallation(HostedCredentials('install', 'secret'), fcmToken: 'fcm-1', locale: 'en'),
    );
    await store.saveAccount(account.id, HostedAccount(instanceId: instance, username: 'daniel'));
  }

  /// `METHOD /path` of every relay request.
  List<String> get relayCalls => [for (final r in relay.requests) '${r.method} ${r.path}'];

  Map<String, dynamic> relayBody(String method, String path) =>
      jsonDecode(relay.requests.lastWhere((r) => r.method == method && r.path == path).body!) as Map<String, dynamic>;

  void _routes() {
    final ok = FakeResponse(200, json: <String, dynamic>{});
    paperless.on(
      'GET',
      '/api/documents/',
      (_) => FakeResponse(
        200,
        json: {'count': 0, 'results': <Object>[]},
        headers: {
          'x-api-version': [apiVersion],
        },
      ),
    );
    paperless.on(
      'GET',
      '/api/ui_settings/',
      (_) => FakeResponse(200, json: {'user': {'id': 1, 'username': 'daniel'}, 'permissions': permissions}),
    );
    paperless.on(
      'GET',
      '/api/workflows/',
      (_) => FakeResponse(200, json: {'count': workflows.length, 'next': null, 'results': workflows}),
    );
    paperless.on('POST', '/api/workflows/', (r) {
      workflows.add({...jsonDecode(r.body!) as Map<String, dynamic>, 'id': 7});
      return FakeResponse(201, json: workflows.last);
    });
    paperless.on('PATCH', '/api/workflows/7/', (r) {
      workflows.single.addAll(jsonDecode(r.body!) as Map<String, dynamic>);
      return FakeResponse(200, json: workflows.single);
    });
    paperless.on('DELETE', '/api/workflows/7/', (_) {
      workflows.clear();
      return FakeResponse(204);
    });

    relay.on('POST', '/v1/installations/challenge', (_) => FakeResponse(200, json: {'nonce': 'nonce-1'}));
    relay.on(
      'POST',
      '/v1/installations',
      (_) => FakeResponse(201, json: {'installation_id': 'install', 'installation_secret': 'secret'}),
    );
    for (final method in ['GET', 'PATCH']) {
      relay.on(method, '/v1/installations/me', (_) => ok);
    }
    relay.on('DELETE', '/v1/installations/me', (_) => FakeResponse(204));
    relay.on(
      'POST',
      '/v1/instances',
      (_) => FakeResponse(
        201,
        json: {'instance_id': 'inst-1', 'webhook_secret': 'hook-1', 'webhook_url': '$relayUrl/v1/hooks/inst-1'},
      ),
    );
    relay.on('POST', '/v1/instances/inst-1/join', (_) => ok);
    relay.on('PUT', '/v1/instances/inst-1/subscription', (_) => ok);
    relay.on('DELETE', '/v1/instances/inst-1/subscription', (_) => FakeResponse(204));
    relay.on('POST', '/v1/instances/inst-1/rotate-secret', (_) => FakeResponse(200, json: {'webhook_secret': 'hook-2'}));
    relay.on('POST', '/v1/instances/inst-1/test', (_) => FakeResponse(202));
    relay.on('GET', '/v1/instances/inst-1/reminders', (_) => FakeResponse(200, json: {'reminders': <Object>[]}));
    relay.on('PUT', '/v1/instances/inst-1/reminders', (_) => FakeResponse(200, json: {'pending': 0}));
  }
}
