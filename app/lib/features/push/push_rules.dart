import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import 'push_payload.dart';
import 'push_server_client.dart';

/// Event types a rule may select (the server rejects the reminder/system types).
const ruleEventTypes = [
  'document_added',
  'document_inbox',
  'document_processed',
  'document_failed',
  'document_updated',
  'document_deleted',
  'tag_added',
  'tag_removed',
  'server_unreachable',
  'server_reachable',
];

const _priorities = ['low', 'default', 'high', 'urgent'];

/// Condition groups the editor can represent: one AND group with at most one
/// "any of" tag, correspondent and document type node.
class RuleFilters {
  const RuleFilters({
    this.tags = const {},
    this.correspondents = const {},
    this.documentTypes = const {},
  });
  final Set<int> tags, correspondents, documentTypes;

  bool get isEmpty =>
      tags.isEmpty && correspondents.isEmpty && documentTypes.isEmpty;

  /// Returns null when the tree uses features this editor cannot express.
  static RuleFilters? parse(Json? tree) {
    if (tree == null) return const RuleFilters();
    if (tree['kind'] != 'group' || (tree['op'] ?? 'and') != 'and') return null;
    final seen = <String>{};
    final sets = <String, Set<int>>{};
    for (final child in (tree['children'] as List? ?? const [])) {
      if (child is! Map) return null;
      final kind = child['kind'];
      final ok = switch (kind) {
        'tags' => (child['mode'] ?? 'any') == 'any',
        'correspondent' || 'document_type' => child['negate'] != true,
        _ => false,
      };
      final ids = child['ids'];
      if (!ok || !seen.add(kind as String) || ids is! List) return null;
      sets[kind] = ids.whereType<int>().toSet();
    }
    return RuleFilters(
      tags: sets['tags'] ?? const {},
      correspondents: sets['correspondent'] ?? const {},
      documentTypes: sets['document_type'] ?? const {},
    );
  }

  Json? toTree() {
    if (isEmpty) return null;
    return {
      'kind': 'group',
      'op': 'and',
      'children': [
        if (tags.isNotEmpty)
          {'kind': 'tags', 'mode': 'any', 'ids': tags.toList()..sort()},
        if (correspondents.isNotEmpty)
          {'kind': 'correspondent', 'ids': correspondents.toList()..sort()},
        if (documentTypes.isNotEmpty)
          {'kind': 'document_type', 'ids': documentTypes.toList()..sort()},
      ],
    };
  }
}

String priorityLabel(BuildContext context, String? priority) {
  final l = context.l10n;
  return switch (priority) {
    'low' => l.pushLow,
    'high' => l.pushHigh,
    'urgent' => l.pushUrgent,
    _ => l.pushDefault,
  };
}

/// Multi-select dialog for tags, correspondents or document types (shared with the reminder editor).
Future<Set<int>?> pickLabels(BuildContext context, String title, Map<int, Label> labels, Set<int> start) {
  final chosen = {...start};
  final entries = labels.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return showDialog<Set<int>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setInner) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in entries)
              CheckboxListTile(
                title: Text(e.name),
                value: chosen.contains(e.id),
                onChanged: (v) => setInner(
                  () => v == true ? chosen.add(e.id) : chosen.remove(e.id),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, chosen),
            child: Text(ctx.l10n.actionApply),
          ),
        ],
      ),
    ),
  );
}

class PushRules extends ConsumerStatefulWidget {
  const PushRules(this.api, this.instanceId, {super.key});
  final PushServerClient api;
  final String instanceId;

  @override
  ConsumerState<PushRules> createState() => _PushRulesState();
}

class _PushRulesState extends ConsumerState<PushRules> {
  late Future<List<Json>> rules = load();

  Future<List<Json>> load() async => [
    for (final r in await widget.api.listRules())
      if (r['instance_id'] == null || r['instance_id'] == widget.instanceId) r,
  ];

  void reload() => setState(() => rules = load());

  Future<void> edit([Json? rule]) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PushRuleEditor(widget.api, widget.instanceId, rule),
      ),
    );
    if (changed == true && mounted) reload();
  }

  Future<void> toggle(Json rule, bool value) async {
    try {
      await widget.api.patchRule(rule['id'], {'enabled': value});
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
    if (mounted) reload();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.pushRules)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => edit(),
        icon: const Icon(Icons.add),
        label: Text(l.pushNewRule),
      ),
      body: FutureBuilder<List<Json>>(
        future: rules,
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorView(error: snap.error!, onRetry: reload);
          }
          final data = snap.data;
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (data.isEmpty) {
            return EmptyState(
              icon: Icons.rule_outlined,
              title: l.pushEmptyRules,
            );
          }
          return RefreshIndicator(
            onRefresh: () async {
              reload();
              await rules;
            },
            child: ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: [
                for (final r in data)
                  SwitchListTile(
                    title: Text(r['name'] as String),
                    subtitle: Text(
                      [
                        priorityLabel(context, r['priority']),
                        if (r['instance_id'] == null) l.pushAll,
                        ...[
                          for (final t in (r['event_types'] as List).take(3))
                            eventLabel(l, t as String),
                        ],
                      ].join(' · '),
                    ),
                    value: r['enabled'] == true,
                    onChanged: (v) => toggle(r, v),
                    secondary: IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: l.actionEdit,
                      onPressed: () => edit(r),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class PushRuleEditor extends ConsumerStatefulWidget {
  const PushRuleEditor(this.api, this.instanceId, this.rule, {super.key});
  final PushServerClient api;
  final String instanceId;
  final Json? rule;

  @override
  ConsumerState<PushRuleEditor> createState() => _PushRuleEditorState();
}

class _PushRuleEditorState extends ConsumerState<PushRuleEditor> {
  late final name = TextEditingController(
    text: widget.rule?['name'] as String? ?? '',
  );
  late bool enabled = widget.rule?['enabled'] != false;
  late bool bypass = widget.rule?['bypass_quiet_hours'] == true;
  late String priority = widget.rule?['priority'] as String? ?? 'default';
  late final Set<String> events = {
    ...?(widget.rule?['event_types'] as List?)?.cast<String>(),
  };
  late final RuleFilters? parsed = RuleFilters.parse(
    widget.rule?['conditions'] as Json?,
  );
  late Set<int> tags = {...?parsed?.tags};
  late Set<int> correspondents = {...?parsed?.correspondents};
  late Set<int> documentTypes = {...?parsed?.documentTypes};
  bool saving = false;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  bool get valid => name.text.trim().isNotEmpty && events.isNotEmpty;

  Future<void> save() async {
    setState(() => saving = true);
    try {
      final fields = <String, dynamic>{
        'name': name.text.trim(),
        'enabled': enabled,
        'event_types': events.toList(),
        'priority': priority,
        'bypass_quiet_hours': bypass,
        // Advanced trees stay untouched; only editable ones are rewritten.
        if (parsed != null)
          'conditions': RuleFilters(
            tags: tags,
            correspondents: correspondents,
            documentTypes: documentTypes,
          ).toTree(),
      };
      if (widget.rule == null) {
        await widget.api.createRule({
          ...fields,
          'instance_id': widget.instanceId,
        });
      } else {
        await widget.api.patchRule(widget.rule!['id'], fields);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        showErrorSnack(context, e);
      }
    }
  }

  Future<void> remove() async {
    final l = context.l10n;
    if (!await confirmDialog(
      context,
      title: l.actionDelete,
      message: name.text,
      confirmLabel: l.actionDelete,
      destructive: true,
    )) {
      return;
    }
    try {
      await widget.api.deleteRule(widget.rule!['id']);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<Set<int>?> pick(String title, Map<int, Label> labels, Set<int> start) =>
      pickLabels(context, title, labels, start);

  Widget filterTile(
    String title,
    Map<int, Label> labels,
    Set<int> value,
    void Function(Set<int>) assign,
  ) => ListTile(
    title: Text(title),
    subtitle: Text(
      value.isEmpty
          ? context.l10n.pushAll
          : value.map((i) => labels[i]?.name ?? '#$i').join(', '),
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: () async {
      final result = await pick(title, labels, value);
      if (result != null && mounted) setState(() => assign(result));
    },
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lookup = ref.watch(lookupProvider).value ?? const Lookup();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.rule == null ? l.pushNewRule : l.pushRules),
        actions: [
          if (widget.rule != null)
            IconButton(
              tooltip: l.actionDelete,
              icon: Icon(Icons.delete_outline, color: context.colors.error),
              onPressed: saving ? null : remove,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          TextField(
            controller: name,
            maxLength: 100,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: l.pushRuleName),
          ),
          SwitchListTile(
            title: Text(l.pushEnabled),
            value: enabled,
            onChanged: (v) => setState(() => enabled = v),
          ),
          SectionHeader(l.pushEvents),
          Wrap(
            spacing: 8,
            children: [
              for (final t in ruleEventTypes)
                FilterChip(
                  label: Text(eventLabel(l, t)),
                  selected: events.contains(t),
                  onSelected: (v) =>
                      setState(() => v ? events.add(t) : events.remove(t)),
                ),
            ],
          ),
          SectionHeader(l.pushPriority),
          SegmentedButton<String>(
            segments: [
              for (final p in _priorities)
                ButtonSegment(value: p, label: Text(priorityLabel(context, p))),
            ],
            selected: {priority},
            onSelectionChanged: (s) => setState(() => priority = s.first),
          ),
          SwitchListTile(
            title: Text(l.pushBypass),
            value: bypass,
            onChanged: (v) => setState(() => bypass = v),
          ),
          SectionHeader(l.pushConditions),
          if (parsed == null)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(l.pushAdvanced),
            )
          else ...[
            filterTile(l.pushTags, lookup.tags, tags, (v) => tags = v),
            filterTile(
              l.pushCorrespondents,
              lookup.correspondents,
              correspondents,
              (v) => correspondents = v,
            ),
            filterTile(
              l.pushDocumentTypes,
              lookup.documentTypes,
              documentTypes,
              (v) => documentTypes = v,
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: valid && !saving ? save : null,
            child: Text(l.actionSave),
          ),
        ],
      ),
    );
  }
}
