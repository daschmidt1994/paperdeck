import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/api_exception.dart';
import 'package:paperdeck/features/push/push_server_client.dart';

import '../helpers/fake_adapter.dart';

PushServerClient _client(FakeAdapter a) => PushServerClient(
  baseUrl: 'https://push.example.com',
  token: 'secret',
  dio: fakeDio(a, baseUrl: 'https://push.example.com'),
);

const _out = {
  'id': 'r1',
  'name': 'Rent',
  'kind': 'custom',
  'config': {},
  'enabled': true,
};

void main() {
  test('listReminders GETs /api/v1/reminders', () async {
    final a = FakeAdapter()
      ..on('GET', '/api/v1/reminders', (_) => FakeResponse(200, json: [_out]));
    final list = await _client(a).listReminders();
    expect(list.single['id'], 'r1');
    expect(a.requests.single.options.headers['Authorization'], 'Bearer secret');
  });

  test('createReminder POSTs the body', () async {
    final a = FakeAdapter()
      ..on('POST', '/api/v1/reminders', (_) => FakeResponse(201, json: _out));
    final out = await _client(a)
        .createReminder({'name': 'Rent', 'kind': 'custom'});
    expect(out['id'], 'r1');
    expect(jsonDecode(a.requests.single.body!), {
      'name': 'Rent',
      'kind': 'custom',
    });
  });

  test('patchReminder PATCHes /reminders/{id}', () async {
    final a = FakeAdapter()
      ..on(
        'PATCH',
        '/api/v1/reminders/r1',
        (_) => FakeResponse(200, json: _out),
      );
    await _client(a).patchReminder('r1', {'enabled': false});
    expect(jsonDecode(a.requests.single.body!), {'enabled': false});
  });

  test('deleteReminder DELETEs and accepts 204', () async {
    final a = FakeAdapter()
      ..on('DELETE', '/api/v1/reminders/r1', (_) => FakeResponse(204));
    await _client(a).deleteReminder('r1');
    expect(a.requests.single.method, 'DELETE');
  });

  test('422 maps to a validation error carrying the server text', () async {
    final a = FakeAdapter()
      ..on(
        'POST',
        '/api/v1/reminders',
        (_) => FakeResponse(
          422,
          json: {
            'detail': 'invalid reminder: the reminder time lies in the past',
          },
        ),
      );
    await expectLater(
      _client(a).createReminder({}),
      throwsA(
        isA<ApiException>()
            .having((e) => e.kind, 'kind', ApiErrorKind.validation)
            .having((e) => e.statusCode, 'status', 422)
            .having(
              (e) => e.message,
              'message',
              'invalid reminder: the reminder time lies in the past',
            ),
      ),
    );
  });

  test('a structured (pydantic) 422 detail is not retained', () async {
    final a = FakeAdapter()
      ..on(
        'PATCH',
        '/api/v1/reminders/r1',
        (_) => FakeResponse(
          422,
          json: {
            'detail': [
              {'input': 'secret-value', 'msg': 'bad'},
            ],
          },
        ),
      );
    await expectLater(
      _client(a).patchReminder('r1', {}),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', isNull)),
    );
  });

  test('404 on delete maps to notFound', () async {
    final a = FakeAdapter();
    await expectLater(
      _client(a).deleteReminder('gone'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.kind,
          'kind',
          ApiErrorKind.notFound,
        ),
      ),
    );
  });
}
