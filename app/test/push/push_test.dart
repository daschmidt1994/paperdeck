import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/accounts/account_store.dart';
import 'package:paperdeck/core/api/api_exception.dart';
import 'package:paperdeck/features/push/push_pairing_uri.dart';
import 'package:paperdeck/features/push/push_payload.dart';
import 'package:paperdeck/features/push/push_server_client.dart';
import 'package:paperdeck/features/push/push_server_store.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

void main() {
  test('pairing validates exact authority and decodes once', () {
    final pair = PushPairingUri.tryParse(
      'paperdeck://push-pair?url=https%3A%2F%2Fhost%2Fpush%2F&token=a%2Bb%3D',
    )!;
    expect(pair.url, 'https://host/push');
    expect(pair.token, 'a+b=');
    for (final uri in [
      'paperdeck://push-pair.evil?url=https://a&token=t',
      'paperdeck://push-pair?url=file:///a&token=t',
      'paperdeck://push-pair?url=https://a&token=t&token=u',
      'paperdeck://push-pair?url=https://a&token=%0Ax%0D%0Ay',
      'paperdeck://push-pair?url=http://&token=t',
      'paperdeck://push-pair?url=https://user@a&token=t',
      'not a code',
    ]) {
      expect(PushPairingUri.tryParse(uri), isNull, reason: uri);
    }
  });

  test('registration and credentials are scoped to a local account', () async {
    final kv = MemorySecureKeyValue();
    final store = PushServerStore(kv);
    await store.save(
      'a',
      const PushServerConnection(
        url: 'https://push',
        apiToken: 'secret',
      ).registered('server', 'device', 'fcm', null),
    );
    expect(kv.data.keys, ['push.a']);
    expect((await store.load('a'))!.instanceId, 'server');
    expect(await store.load('b'), isNull);
    await AccountStore(kv).remove('a');
    expect(await store.load('a'), isNull);
  });

  test('localized labels, privacy, categories and account deep links', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final de = lookupAppLocalizations(const Locale('de'));
    for (final doc in ['42', 42]) {
      final p = PushPayload({
        'id': 'event',
        'instance': 'server',
        'doc': doc,
        'type': 'document_failed',
        'title': 'Example',
      });
      expect(p.category, PushCategory.errors);
      expect(p.text(de), 'Dokumentverarbeitung fehlgeschlagen · Example');
      expect(p.text(en), 'Document processing failed · Example');
      expect(p.tapData.containsKey('title'), isFalse);
      expect(p.route({'server': 'local'}), '/documents/42?account=local');
      expect(p.route({'other': 'local'}), isNull);
    }
    const hidden = PushPayload({
      'type': 'hidden',
      'doc': 1,
      'instance': 's',
      'title': 'secret',
    });
    expect(hidden.text(de), 'Neue Benachrichtigung');
    expect(hidden.route({'s': 'a'}), isNull);
    expect(
      const PushPayload({'type': 'invoice_due'}).category,
      PushCategory.reminders,
    );
    expect(
      const PushPayload({'type': 'document_added'}).category,
      PushCategory.documents,
    );
    expect(const PushPayload({'type': 'test'}).category, PushCategory.server);
  });

  final adapter = FakeAdapter();
  final api = PushServerClient(
    baseUrl: 'https://push.example/proxy/',
    token: 'key',
    dio: fakeDio(adapter),
  );
  void on(String method, String path, [Object? result = const {'id': 'id'}]) {
    adapter.on(method, '/proxy/api/v1/$path', (r) {
      expect(r.options.headers['Authorization'], 'Bearer key');
      expect(r.options.followRedirects, isFalse);
      return FakeResponse(result == null ? 204 : 200, json: result);
    });
  }

  Json body() => jsonDecode(adapter.requests.last.body!) as Json;
  test(
    'authenticated instance creation and workflow setup use exact paths',
    () async {
      on('GET', 'status', {
        'transports': ['apns'],
      });
      on('GET', 'me');
      on('GET', 'instances', []);
      on('GET', 'vapid', {'public_key': 'pub'});
      expect((await api.status())['transports'], ['apns']);
      await api.me();
      expect(await api.listInstances(), isEmpty);
      expect(await api.vapidPublicKey(), 'pub');
      on('POST', 'instances');
      await api.createInstance(
        name: 'Main',
        baseUrl: 'https://paper',
        token: 'paperKey',
      );
      expect(body(), {
        'name': 'Main',
        'base_url': 'https://paper',
        'token': 'paperKey',
      });
      on('POST', 'instances/i/paperless-workflow');
      await api.setupWorkflow('i');
      expect(body(), {'rotate_secret': true});
    },
  );
  test(
    'device lifecycle uses encrypted token input and restricts subscription',
    () async {
      on('POST', 'devices');
      on('PATCH', 'devices/d');
      on('POST', 'devices/d/test');
      on('DELETE', 'devices/d', null);
      await api.registerDevice(
        name: 'phone',
        transport: 'fcm',
        instanceId: 'i',
        subscription: {'fcm_token': 'registration'},
      );
      expect(body(), {
        'name': 'phone',
        'transport': 'fcm',
        'platform': 'android',
        'instance_ids': ['i'],
        'fcm_token': 'registration',
      });
      await api.patchDevice('d', {'quiet_start': null, 'quiet_end': null});
      expect(body().containsKey('quiet_start'), isTrue);
      await api.testDevice('d');
      await api.deleteDevice('d');
    },
  );
  test('rules and cursor pagination', () async {
    on('GET', 'rules', []);
    on('POST', 'rules');
    on('PATCH', 'rules/r');
    on('DELETE', 'rules/r', null);
    await api.listRules();
    await api.createRule({
      'event_types': ['document_added'],
    });
    await api.patchRule('r', {'enabled': false});
    expect(body()['enabled'], false);
    await api.deleteRule('r');
    on('GET', 'events', {'items': []});
    await api.listEvents(device: 'd', cursor: 'abc=', unread: true);
    expect(adapter.requests.last.query, {
      'device': 'd',
      'cursor': 'abc=',
      'limit': '50',
      'unread': 'true',
    });
    on('POST', 'events/e/read');
    await api.markRead('e', device: 'd');
    expect(adapter.requests.last.query['device'], 'd');
  });
  test('errors do not expose echoed tokens', () async {
    adapter.on(
      'GET',
      '/proxy/api/v1/me',
      (r) => FakeResponse(422, json: {'detail': 'secret'}),
    );
    await expectLater(
      api.me(),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', null)),
    );
  });
}
