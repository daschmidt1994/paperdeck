import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/accounts/account_store.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/push/hosted/hosted_bootstrap.dart';
import 'package:paperdeck/features/push/hosted/hosted_keep_alive.dart';
import 'package:paperdeck/features/push/hosted/hosted_manager.dart';
import 'package:paperdeck/features/push/hosted/hosted_store.dart';
import 'package:paperdeck/features/reminders/hosted_reminder_sync.dart';
import 'package:paperdeck/features/reminders/reminder_model.dart';
import 'package:paperdeck/features/reminders/reminders_providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../helpers/fake_adapter.dart';
import 'harness.dart';

Map<String, dynamic> hook() => {
  'id': 7,
  'enabled': true,
  'actions': [
    {
      'id': 1,
      'type': 4,
      'webhook': {
        'id': 2,
        'url': '$relayUrl/v1/hooks/inst-1',
        'headers': {'X-Paperdeck-Secret': 'hook-1'},
      },
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Harness h;
  HostedManager manager() => h.container.read(hostedManagerProvider);

  Future<void> setUpHarness({DateTime? now}) async {
    h = await Harness.create(now: now);
    addTearDown(h.dispose);
    await h.subscribed();
  }

  test('a logged-out account is unsubscribed and the installation deleted', () async {
    await setUpHarness();
    await AccountStore(h.kv).remove('a1');
    await manager().reconcile();
    expect(h.relayCalls, ['DELETE /v1/instances/inst-1/subscription', 'DELETE /v1/installations/me']);
    expect(await h.store.installation(), isNull);
    expect(await h.store.accounts(), isEmpty);
  });

  test('an unreachable relay keeps the entry for the next run', () async {
    await setUpHarness();
    await AccountStore(h.kv).remove('a1');
    h.relay.on('DELETE', '/v1/instances/inst-1/subscription', (_) => FakeResponse(503));
    await manager().reconcile();
    expect(await h.store.accounts(), hasLength(1));
  });

  test('a rotated secret is written into the workflow, and retried if that fails', () async {
    await setUpHarness();
    h.workflows.add(hook());
    h.paperless.on('PATCH', '/api/workflows/7/', (_) => FakeResponse(500));
    await expectLater(manager().rotateSecret('a1'), throwsA(anything));
    expect((await h.store.account('a1'))!.pendingSecret, 'hook-2');

    h.paperless.on('PATCH', '/api/workflows/7/', (r) => FakeResponse(200, json: <String, dynamic>{}));
    await manager().applyPendingSecret('a1');
    expect(h.paperless.requests.last.body, contains('hook-2'));
    expect((await h.store.account('a1'))!.pendingSecret, isNull);
  });

  test('the secret is not rotated without permission to store it', () async {
    await setUpHarness();
    h.workflows.add(hook());
    h.permissions = ['view_workflow'];
    await expectLater(manager().rotateSecret('a1'), throwsA(isA<HostedException>()));
    expect(h.relay.requests, isEmpty);
  });

  test('a purged installation registers again', () async {
    await setUpHarness();
    h.relay.on('PATCH', '/v1/installations/me', (_) => FakeResponse(401, json: {'detail': 'unauthorized'}));
    await manager().register();
    expect(h.relayCalls, contains('POST /v1/installations'));
    expect(await h.store.accounts(), isEmpty);
  });

  test('a second account of the same Paperless server is refused', () async {
    await setUpHarness();
    await AccountStore(h.kv).save(
      const ServerAccount(id: 'a2', baseUrl: 'https://paperless.example.com', username: 'other'),
      secrets: const AccountSecrets(token: 't'),
    );
    h.workflows.add(hook());
    final client = h.container.read(accountClientProvider);
    await expectLater(
      manager().connectInstance((await client(account))!, 'a2'),
      throwsA(isA<HostedException>().having((e) => e.problem, 'problem', HostedProblem.duplicateAccount)),
    );
  });

  test('a rejected push token is sent again before retrying the test push', () async {
    await setUpHarness();
    var calls = 0;
    h.relay.on(
      'POST',
      '/v1/instances/inst-1/test',
      (_) => calls++ == 0 ? FakeResponse(409, json: {'detail': 'token_gone'}) : FakeResponse(202),
    );
    await manager().sendTest('inst-1');
    expect(h.relayCalls, [
      'POST /v1/instances/inst-1/test',
      'PATCH /v1/installations/me',
      'POST /v1/instances/inst-1/test',
    ]);
  });

  test('the keep-alive call is made on start and otherwise at most daily', () async {
    await setUpHarness();
    Future<void> run(DateTime now, {bool force = false}) => hostedKeepAlive(
      h.store,
      h.container.read(hostedClientFactoryProvider),
      now: now,
      force: force,
    );
    final first = DateTime.utc(2027, 1, 1, 8);
    await run(first);
    await run(first.add(const Duration(hours: 23)));
    expect(h.relayCalls, ['GET /v1/installations/me']);
    await run(first.add(const Duration(hours: 23)), force: true);
    await run(first.add(const Duration(days: 3)));
    expect(h.relayCalls, hasLength(3));
  });

  test('app start reaches the relay even when Paperless does not answer', () async {
    await setUpHarness();
    await h.db.putReminderRule('a1', {'name': 'n', 'kind': 'inbox_age', 'config': <String, dynamic>{}});
    h.paperless.on('GET', '/api/documents/', (_) => FakeResponse(503));
    h.container.read(hostedBootstrapProvider);
    await h.container.read(sessionProvider.future);
    await pumpEventQueue(times: 200);
    expect(h.relayCalls, contains('GET /v1/installations/me'));
  });

  test('token changes are sent once', () async {
    await setUpHarness();
    await manager().refreshInstallation(fcmToken: 'fcm-1');
    expect(h.relay.requests, isEmpty);
    await manager().refreshInstallation(fcmToken: 'fcm-2');
    expect(h.relayBody('PATCH', '/v1/installations/me'), {'fcm_token': 'fcm-2', 'locale': 'en'});
    expect((await h.store.installation())!.fcmToken, 'fcm-2');
  });

  test('reminder rules stay local; only keys, times and document ids are sent', () async {
    await setUpHarness(now: DateTime.utc(2026, 12, 25, 12));
    h.paperless.on('GET', '/api/documents/', (r) {
      expect(r.query['custom_field_query'], '[5,"range",["2026-12-25","2027-02-26"]]');
      return FakeResponse(
        200,
        json: {
          'count': 1,
          'results': [
            {
              'id': 345,
              'custom_fields': [
                {'field': 5, 'value': '2027-01-31'},
              ],
            },
          ],
        },
      );
    });
    final actions = h.container.read(reminderActionsProvider);
    final created = await actions.create(
      ReminderDraft(preset: ReminderPreset.invoiceDue, name: 'Secret name', tz: 'Europe/Vienna', fieldId: 5),
    );
    expect(h.relayBody('PUT', '/v1/instances/inst-1/reminders'), {
      'reminders': [
        {'key': 'r${created.id}:doc345:2027-01-31', 'fire_at': '2027-01-28T07:00:00Z', 'doc_id': 345},
      ],
    });
    expect(h.relay.requests.map((r) => r.body ?? '').join(), isNot(contains('Secret name')));
    expect((await actions.list()).single.nextRunAt!.toUtc(), DateTime.utc(2027, 1, 28, 7));

    await actions.setEnabled(created.id, false);
    expect(h.relayBody('PUT', '/v1/instances/inst-1/reminders'), {'reminders': <Object>[]});
    await actions.delete(created.id);
    expect(await actions.list(), isEmpty);
  });

  test('a failed relay does not lose an edited rule', () async {
    await setUpHarness();
    h.relay.on('GET', '/v1/instances/inst-1/reminders', (_) => FakeResponse(503));
    final actions = h.container.read(reminderActionsProvider);
    await actions.create(
      ReminderDraft(preset: ReminderPreset.custom, name: 'x', tz: 'UTC', at: DateTime(2099)),
    );
    expect(await h.db.reminderRules('a1'), hasLength(1));
    await expectLater(h.container.read(hostedReminderSyncProvider).sync('a1'), throwsA(anything));
  });

  test('version 1 databases get the reminder tables; a cache purge keeps the rules', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('hosted_db');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/cache.db';
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          for (final t in ['kv_cache', 'offline_docs', 'upload_queue', 'sync_log']) {
            await db.execute('CREATE TABLE $t(account_id TEXT, created_at INTEGER)');
          }
        },
      ),
    );
    await old.close();
    final db = await CacheDb.open(path, factory: databaseFactoryFfi);
    final id = await db.putReminderRule('a', {'name': 'x'});
    await db.clearAccount('a', keepUploads: true);
    expect((await db.reminderRules('a')).single['id'], id);
    await db.deleteReminderRule('a', id);
    // Ids are not reused, so a new rule never inherits fired keys.
    expect(await db.putReminderRule('a', {'name': 'y'}), isNot(id));
    await db.clearAccount('a', support: dir);
    expect(await db.reminderRules('a'), isEmpty);
    await db.close();
  });

  test('disabled mode: an account without hosted push has none', () async {
    await setUpHarness();
    await h.store.removeAccount('a1');
    expect(await h.container.read(hostedAccountProvider.future), isNull);
    expect(const HostedAccount(instanceId: 'i', username: 'u').toJson().containsKey('pending_secret'), isFalse);
  });
}
