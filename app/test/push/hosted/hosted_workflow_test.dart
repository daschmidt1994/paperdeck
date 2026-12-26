import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/push/hosted/hosted_workflow.dart';

import 'harness.dart';

void main() {
  final body = hostedWorkflowBody('$relayUrl/v1/hooks/abc', 'secret', order: 3);

  test('workflow body matches the contract', () {
    expect(body, {
      'name': 'Paperdeck Push',
      'order': 3,
      'enabled': true,
      'triggers': [
        {
          'type': 2,
          'sources': [1, 2, 3, 4],
        },
      ],
      'actions': [
        {
          'type': 4,
          'webhook': {
            'url': '$relayUrl/v1/hooks/abc',
            'use_params': true,
            'as_json': false,
            'params': {'doc_id': '{{doc_id}}', 'user': '{{owner_username}}'},
            'body': null,
            'headers': {'X-Paperdeck-Secret': 'secret'},
            'include_document': false,
          },
        },
      ],
    });
  });

  test('every field exists in the Paperless OpenAPI schema', () {
    final spec = jsonDecode(File('../docs/research/paperless-ngx-3.6.2-openapi.json').readAsStringSync()) as Map;
    final schemas = spec['components']['schemas'] as Map;
    void check(String schema, Map<String, dynamic> value) {
      final known = (schemas[schema]['properties'] as Map).keys;
      expect(value.keys.where((k) => !known.contains(k)), isEmpty, reason: schema);
    }

    check('WorkflowRequest', body);
    check('WorkflowTriggerRequest', (body['triggers'] as List).single);
    check('WorkflowActionRequest', (body['actions'] as List).single);
    check('WorkflowActionWebhookRequest', (body['actions'] as List).single['webhook']);
    expect(schemas['WorkflowTriggerTypeEnum']['description'], contains('`2` - Document Added'));
    expect(schemas['WorkflowActionTypeEnum']['description'], contains('`4` - Webhook'));
  });

  Map<String, dynamic> workflow(int id, String url, {bool enabled = true}) => {
    'id': id,
    'name': 'Paperdeck Push',
    'enabled': enabled,
    'actions': [
      {'id': 1, 'type': 1, 'assign_title': 'x'},
      {
        'id': 2,
        'type': 4,
        'webhook': {
          'id': 9,
          'url': url,
          'headers': {'X-Paperdeck-Secret': 's$id'},
        },
      },
    ],
  };

  test('finds only webhooks of this relay, preferring enabled ones', () {
    final found = findRelayWorkflow([
      workflow(1, 'https://other.example.com/v1/hooks/a'),
      workflow(2, '$relayUrl/api/v1/hooks/paperless/b'),
      workflow(3, '$relayUrl/v1/hooks/c', enabled: false),
      workflow(4, '$relayUrl/v1/hooks/d'),
    ], relayUrl)!;
    expect((found.id, found.instanceId, found.secret), (4, 'd', 's4'));
    expect(findRelayWorkflow([workflow(3, '$relayUrl/v1/hooks/c', enabled: false)], relayUrl)!.enabled, isFalse);
    expect(findRelayWorkflow([workflow(4, '$relayUrl/v1/hooks/d')], relayUrl, instanceId: 'x'), isNull);
    expect(findRelayWorkflow([workflow(1, 'not a url')], relayUrl), isNull);
  });

  test('matches by URL prefix, including a relay below a path', () {
    const relay = 'https://Relay.example.com:443/push';
    expect(
      findRelayWorkflow([workflow(1, 'https://relay.example.com/push/v1/hooks/a')], relay)?.instanceId,
      'a',
    );
    for (final url in [
      'https://relay.example.com/v1/hooks/a',
      'https://relay.example.com/push/x/v1/hooks/a',
      'https://relay.example.com.evil.example.com/push/v1/hooks/a',
      'https://relay.example.com/push/api/v1/hooks/paperless/a',
    ]) {
      expect(findRelayWorkflow([workflow(1, url)], relay), isNull, reason: url);
    }
  });

  test('a taken workflow name is not reused', () {
    expect(freeWorkflowName([]), 'Paperdeck Push');
    expect(
      freeWorkflowName([
        {'name': 'Paperdeck Push'},
        {'name': 'Paperdeck Push 2'},
      ]),
      'Paperdeck Push 3',
    );
  });

  test('an update keeps foreign actions and the webhook id', () {
    final found = findRelayWorkflow([workflow(4, '$relayUrl/v1/hooks/d')], relayUrl)!;
    final actions = found.actionsWith('$relayUrl/v1/hooks/e', 'new');
    expect(actions.first, {'id': 1, 'type': 1, 'assign_title': 'x'});
    expect((actions.last as Map)['id'], 2);
    expect((actions.last as Map)['webhook']['id'], 9);
    expect((actions.last as Map)['webhook']['headers'], {'X-Paperdeck-Secret': 'new'});
    expect(found.otherActions, hasLength(1));
  });
}
