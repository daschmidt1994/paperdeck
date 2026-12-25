/// The "Paperdeck Push" Paperless-ngx workflow of the hosted mode (`docs/dev/hosted-push-api.md` § Webhook).
/// Field names follow `Workflow`, `WorkflowTrigger` and `WorkflowActionWebhook` of the Paperless OpenAPI schema.
library;

const hostedWorkflowName = 'Paperdeck Push';
const hostedSecretHeader = 'X-Paperdeck-Secret';

/// `WorkflowTriggerTypeEnum` 2 "Document Added", `WorkflowActionTypeEnum` 4 "Webhook", every `SourcesEnum`.
const _documentAdded = 2, _webhook = 4;
const _sources = [1, 2, 3, 4];

Map<String, dynamic> hostedWebhook(String url, String secret, {Object? id}) => {
  'id': ?id,
  'url': url,
  'use_params': true,
  'as_json': false,
  'params': {'doc_id': '{{doc_id}}', 'user': '{{owner_username}}'},
  'body': null,
  'headers': {hostedSecretHeader: secret},
  // Document content never leaves the Paperless server.
  'include_document': false,
};

/// [hostedWorkflowName], or a numbered variant when another workflow (e.g. of a self-hosted push server) has it:
/// workflow names are unique in Paperless. The workflow is identified by its webhook URL, never by this name.
String freeWorkflowName(List<Map<String, dynamic>> workflows) {
  final taken = {for (final w in workflows) w['name']};
  var name = hostedWorkflowName;
  for (var n = 2; taken.contains(name); n++) {
    name = '$hostedWorkflowName $n';
  }
  return name;
}

/// [order] places the workflow after the existing ones, so owners assigned by them are already set.
Map<String, dynamic> hostedWorkflowBody(String url, String secret, {int order = 0, String name = hostedWorkflowName}) => {
  'name': name,
  'order': order,
  'enabled': true,
  'triggers': [
    {'type': _documentAdded, 'sources': _sources},
  ],
  'actions': [
    {'type': _webhook, 'webhook': hostedWebhook(url, secret)},
  ],
};

/// An existing workflow that calls the relay.
class RelayWorkflow {
  const RelayWorkflow(this.workflow, this.actionIndex, this.instanceId, this.secret);

  final Map<String, dynamic> workflow;
  final int actionIndex;
  final String instanceId;
  final String? secret;

  int get id => workflow['id'] as int;
  bool get enabled => workflow['enabled'] != false;
  List<dynamic> get _actions => workflow['actions'] as List;

  /// The actions with the relay webhook pointing to [url]/[secret]; all other actions stay unchanged.
  List<dynamic> actionsWith(String url, String secret) => [
    for (var i = 0; i < _actions.length; i++)
      if (i == actionIndex)
        {
          ..._actions[i] as Map<String, dynamic>,
          'webhook': hostedWebhook(url, secret, id: (_actions[i]['webhook'] as Map)['id']),
        }
      else
        _actions[i],
  ];

  /// The actions without the relay webhook.
  List<dynamic> get otherActions => [
    for (var i = 0; i < _actions.length; i++)
      if (i != actionIndex) _actions[i],
  ];

  /// The relay URL of this workflow (kept when only the secret changes).
  String get url => (_actions[actionIndex]['webhook'] as Map)['url'] as String;
}

/// Finds webhooks of the relay: URLs starting with `<relayUrl>/v1/hooks/` followed by the instance id.
/// The self-hosted push server's `/api/v1/hooks/paperless/…` does not match, whatever its name. With [instanceId] only that instance
/// is accepted; otherwise enabled workflows come first.
RelayWorkflow? findRelayWorkflow(List<Map<String, dynamic>> workflows, String relayUrl, {String? instanceId}) {
  // `Uri` normalises the case of scheme and host and drops default ports on both sides.
  final prefix = '${Uri.parse(relayUrl)}/v1/hooks/';
  final instance = RegExp(r'^([A-Za-z0-9-]+)/?$');
  RelayWorkflow? disabled;
  for (final workflow in workflows) {
    final actions = workflow['actions'] as List? ?? const [];
    for (var i = 0; i < actions.length; i++) {
      final action = actions[i] as Map<String, dynamic>;
      final hook = action['webhook'];
      if (action['type'] != _webhook || hook is! Map) continue;
      final url = Uri.tryParse('${hook['url']}')?.toString();
      if (url == null || !url.startsWith(prefix)) continue;
      final id = instance.firstMatch(url.substring(prefix.length))?[1];
      if (id == null || (instanceId != null && id != instanceId)) continue;
      final headers = hook['headers'];
      final secret = headers is Map ? headers[hostedSecretHeader] : null;
      final found = RelayWorkflow(workflow, i, id, secret is String && secret.isNotEmpty ? secret : null);
      if (found.enabled) return found;
      disabled ??= found;
    }
  }
  return disabled;
}
