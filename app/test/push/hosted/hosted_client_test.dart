import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/api_exception.dart';
import 'package:paperdeck/features/push/hosted/hosted_push_client.dart';

import '../../helpers/fake_adapter.dart';

void main() {
  late FakeAdapter adapter;
  late HostedPushClient api;

  setUp(() {
    adapter = FakeAdapter();
    api = HostedPushClient(
      baseUrl: 'https://relay.example.com/',
      credentials: const HostedCredentials('id', 'sec'),
      dio: fakeDio(adapter),
    );
  });

  void on(String method, String path, [Object? json, int status = 200]) =>
      adapter.on(method, '/v1/$path', (r) {
        expect(r.options.followRedirects, isFalse);
        return FakeResponse(status, json: json);
      });
  Object? body() => jsonDecode(adapter.requests.last.body!);

  test('installation endpoints', () async {
    on('POST', 'installations/challenge', {'nonce': 'n'});
    on('POST', 'installations', {'installation_id': 'i', 'installation_secret': 's'}, 201);
    on('GET', 'installations/me', {'id': 'i'});
    on('PATCH', 'installations/me', {'id': 'i'});
    on('DELETE', 'installations/me', null, 204);

    expect(await api.challenge(), 'n');
    final credentials = await api.register(
      nonce: 'n',
      integrityToken: null,
      platform: 'android',
      fcmToken: 't',
      locale: 'de',
    );
    expect((credentials.id, credentials.secret), ('i', 's'));
    expect(body(), {'nonce': 'n', 'integrity_token': null, 'platform': 'android', 'fcm_token': 't', 'locale': 'de'});
    await api.me();
    expect(adapter.requests.last.options.headers['Authorization'], 'Bearer id.sec');
    await api.patchMe(fcmToken: 'u');
    expect(body(), {'fcm_token': 'u'});
    await api.deleteMe();
  });

  test('instance endpoints', () async {
    on('POST', 'instances', {'instance_id': 'x', 'webhook_secret': 'w', 'webhook_url': 'https://r/v1/hooks/x'}, 201);
    on('POST', 'instances/x/join', {'instance_id': 'x'});
    on('POST', 'instances/x/rotate-secret', {'webhook_secret': 'w2'});
    on('PUT', 'instances/x/subscription', {'instance_id': 'x', 'enabled': true});
    on('DELETE', 'instances/x/subscription', null, 204);
    on('POST', 'instances/x/test', null, 202);

    final instance = await api.createInstance();
    expect((instance.id, instance.webhookSecret), ('x', 'w'));
    expect(body(), <String, dynamic>{});
    await api.join('x', 'w');
    expect(body(), {'webhook_secret': 'w'});
    expect(await api.rotateSecret('x'), 'w2');
    await api.putSubscription(
      'x',
      username: 'daniel',
      enabled: true,
      quietHours: const QuietHours(start: '22:00', end: '07:00', tz: 'Europe/Vienna'),
    );
    expect(body(), {
      'username': 'daniel',
      'enabled': true,
      'quiet_hours': {'start': '22:00', 'end': '07:00', 'tz': 'Europe/Vienna'},
    });
    await api.deleteSubscription('x');
    await api.test('x');
  });

  test('reminder endpoints use RFC 3339 and send no texts', () async {
    on('PUT', 'instances/x/reminders', {'pending': 2});
    on('GET', 'instances/x/reminders', {
      'reminders': [
        {'key': 'r1:2027-01-01', 'fire_at': '2027-01-01T07:00:00Z', 'doc_id': null, 'fired_at': null},
      ],
    });
    final pending = await api.putReminders('x', [
      HostedReminder(key: 'r12:doc345:2027-01-31', fireAt: DateTime.utc(2027, 1, 24, 7), docId: 345),
      HostedReminder(key: 'r1:2027-01-31', fireAt: DateTime.utc(2027, 1, 31, 7, 30, 0, 123)),
    ]);
    expect(pending, 2);
    expect(body(), {
      'reminders': [
        {'key': 'r12:doc345:2027-01-31', 'fire_at': '2027-01-24T07:00:00Z', 'doc_id': 345},
        {'key': 'r1:2027-01-31', 'fire_at': '2027-01-31T07:30:00Z'},
      ],
    });
    final list = await api.reminders('x');
    expect(list.single.fireAt, DateTime.utc(2027, 1, 1, 7));
    expect(list.single.firedAt, isNull);
  });

  test('errors carry the contract code only', () async {
    on('POST', 'instances/x/join', {'detail': 'instance_full'}, 409);
    on('GET', 'installations/me', {'detail': 'Echo of a secret value!'}, 401);
    await expectLater(
      api.join('x', 'w'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.message, 'message', 'instance_full')
            .having((e) => e.statusCode, 'status', 409),
      ),
    );
    await expectLater(
      api.me(),
      throwsA(
        isA<ApiException>()
            .having((e) => e.message, 'message', isNull)
            .having((e) => e.kind, 'kind', ApiErrorKind.unauthorized),
      ),
    );
  });
}
