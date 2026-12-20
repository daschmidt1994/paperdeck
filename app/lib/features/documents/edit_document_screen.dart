import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import 'custom_field_input.dart';
import 'custom_field_utils.dart';
import 'document_results.dart';
import 'pickers.dart';

final _suggestions = FutureProvider.autoDispose.family<Map<String, dynamic>, int>(
  (ref, id) => ref.watch(clientProvider).suggestions(id),
  retry: (_, _) => null,
);

class EditDocumentScreen extends ConsumerStatefulWidget {
  const EditDocumentScreen({super.key, required this.document});
  final Document document;
  @override
  ConsumerState<EditDocumentScreen> createState() => _EditDocumentScreenState();
}

class _EditDocumentScreenState extends ConsumerState<EditDocumentScreen> {
  late final accountId = ref.read(activeAccountProvider).id;
  Document get doc => widget.document;
  final form = GlobalKey<FormState>();
  late final title = TextEditingController(text: doc.title);
  late final asn = TextEditingController(text: doc.archiveSerialNumber?.toString());
  late DateTime? date = doc.created;
  late final labels = <LabelKind, Set<int>>{
    LabelKind.tag: doc.tags.toSet(),
    LabelKind.correspondent: {?doc.correspondent},
    LabelKind.documentType: {?doc.documentType},
    LabelKind.storagePath: {?doc.storagePath},
  };
  late final values = <int, Object?>{for (final item in doc.customFields) item.field: item.value};
  final created = <Label>[];
  Map<String, List<String>> errors = {};
  bool busy = false;
  @override
  void dispose() {
    title.dispose();
    asn.dispose();
    super.dispose();
  }

  Map<String, dynamic> changes(Lookup lookup) {
    final number = int.tryParse(asn.text.trim(), radix: 10);
    final tags = {...labels[LabelKind.tag]!};
    if (ref.read(appSettingsProvider).removeInboxTagsOnSave) tags.removeAll(lookup.inboxTagIds);
    final fields = [
      for (final entry in values.entries) CustomFieldValue(field: entry.key, value: entry.value).toJson(),
    ];
    final previous = doc.toJson();
    return {
      if (title.text != doc.title && title.text.trim() != doc.title) 'title': title.text.trim(),
      if (number != doc.archiveSerialNumber) 'archive_serial_number': number,
      if (date != null && date != doc.created) 'created': ymd(date!),
      for (final entry in labels.entries)
        if (entry.key != LabelKind.tag && entry.value.firstOrNull != previous[entry.key.field])
          entry.key.field: entry.value.firstOrNull,
      if (!setEquals(tags, doc.tags.toSet())) 'tags': tags.toList(),
      if (jsonEncode(fields) != jsonEncode(previous['custom_fields'])) 'custom_fields': fields,
    };
  }

  Future<void> save(Lookup lookup) async {
    setState(() => errors = {});
    final invalid = form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      Scrollable.ensureVisible(invalid.first.context);
      return;
    }
    final patch = changes(lookup);
    if (patch.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() => busy = true);
    try {
      final updated = await ref.read(clientProvider).updateDocument(doc.id, patch);
      if (!mounted) return;
      invalidateDocuments(ref);
      showSnack(context, context.l10n.docsSaved);
      Navigator.pop(context, updated);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => errors = e.fieldErrors);
      showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> next() async {
    setState(() => busy = true);
    try {
      final result = await ref.read(clientProvider).nextAsn();
      if (!mounted) return;
      if (result == null) {
        showSnack(context, context.l10n.errorUnknown);
      } else {
        asn.text = '$result';
      }
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> create(LabelKind kind) async {
    final l = context.l10n;
    String name = '', path = '';
    final key = GlobalKey<FormState>();
    String? requiredText(String? v) => v == null || v.trim().isEmpty ? l.loginRequired : null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(kind.title(context)),
        content: Form(
          key: key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                autofocus: true,
                validator: requiredText,
                decoration: InputDecoration(labelText: l.docsName),
                onChanged: (v) => name = v.trim(),
              ),
              if (kind == LabelKind.storagePath)
                TextFormField(
                  validator: requiredText,
                  decoration: InputDecoration(labelText: l.docsPath),
                  onChanged: (v) => path = v.trim(),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.actionCancel)),
          FilledButton(
            onPressed: () {
              if (key.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: Text(l.actionCreate),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || ref.read(activeAccountProvider).id != accountId) return;
    setState(() => busy = true);
    try {
      final item = await ref.read(clientProvider).createLabel(Label(id: 0, kind: kind, name: name, path: path));
      if (!mounted) return;
      created.add(item);
      select(kind, item.id);
      ref.invalidate(labelsProvider(kind));
      ref.invalidate(statisticsProvider);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void select(LabelKind kind, int id) => setState(() {
    if (kind == LabelKind.tag) {
      labels[kind]!.add(id);
    } else {
      labels[kind] = {id};
    }
  });

  String? error(String key) => errors[key]?.join('\n');
  Widget errorLabel(String key) =>
      error(key) == null ? const SizedBox.shrink() : Text(error(key)!, style: TextStyle(color: context.colors.error));

  Widget picker(Lookup lookup, LabelKind kind) {
    final all = {
      ...lookup.of(kind),
      for (final item in created)
        if (item.kind == kind) item.id: item,
    };
    final multi = kind == LabelKind.tag;
    final name = kind.title(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(name),
          subtitle: Text(selectedNames(all, labels[kind]!, context.l10n.docsNone)),
          trailing: IconButton(
            tooltip: context.l10n.actionCreate,
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => create(kind),
          ),
          onTap: () async {
            final ids = await pickItems(
              context,
              name,
              labelNames(all),
              initial: labels[kind]!,
              multi: multi,
              clearable: !multi,
            );
            if (mounted && ids != null) setState(() => labels[kind] = ids);
          },
        ),
        errorLabel(kind.field),
      ],
    );
  }

  Widget suggestions(Lookup lookup) {
    final suggestion = ref.watch(_suggestions(doc.id));
    if (suggestion.hasError) {
      return TextButton.icon(
        onPressed: () => ref.invalidate(_suggestions(doc.id)),
        icon: const Icon(Icons.refresh),
        label: Text(context.l10n.docsSuggestions),
      );
    }
    if (!suggestion.hasValue) return const LinearProgressIndicator();
    final data = suggestion.requireValue;
    final chips = <Widget>[];
    for (final kind in LabelKind.values) {
      for (final id in (data[kind.endpoint] as List? ?? []).whereType<int>()) {
        final item = lookup.of(kind)[id];
        if (item == null || labels[kind]!.contains(id)) continue;
        chips.add(ActionChip(label: Text('${kind.title(context)} · ${item.name}'), onPressed: () => select(kind, id)));
      }
    }
    for (final raw in (data['dates'] as List? ?? []).whereType<String>()) {
      final day = DateTime.tryParse(raw);
      if (day == null || day == date) continue;
      chips.add(ActionChip(label: Text(formatDate(context, day)), onPressed: () => setState(() => date = day)));
    }
    return chips.isEmpty
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(context.l10n.docsSuggestions),
              Wrap(spacing: 6, children: chips),
            ],
          );
  }

  Widget custom(Lookup lookup) {
    final l = context.l10n;
    final available = {
      for (final f in lookup.customFields.values)
        if (!values.containsKey(f.id)) f.id: f.name,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(l.docsCustomFields),
        errorLabel('custom_fields'),
        for (final id in values.keys)
          Padding(
            key: ValueKey(id),
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: lookup.customFields[id] == null
                      ? Text('#$id · ${values[id] ?? ''}')
                      : CustomFieldInput(
                          documentId: doc.id,
                          field: lookup.customFields[id]!,
                          value: values[id],
                          onChanged: (v) => setState(() => values[id] = v),
                        ),
                ),
                IconButton(
                  tooltip: l.docsRemoveField,
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => setState(() => values.remove(id)),
                ),
              ],
            ),
          ),
        if (available.isNotEmpty)
          OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: Text(l.docsAddField),
            onPressed: () async {
              final ids = await pickItems(context, l.docsAddField, available);
              if (ids != null && mounted) setState(() => values[ids.single] = null);
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (ref.watch(activeAccountProvider).id != accountId) {
      return Scaffold(
        appBar: AppBar(),
        body: ErrorView(error: ApiException(ApiErrorKind.cancelled)),
      );
    }
    final lookup = ref.watch(lookupProvider);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.docsEditTitle),
          actions: [
            TextButton(
              onPressed: busy || !lookup.hasValue ? null : () => save(lookup.requireValue),
              child: Text(l.actionSave),
            ),
          ],
        ),
        body: SafeArea(
          child: AsyncView(
            value: lookup,
            onRetry: () => invalidateMetadata(ref.invalidate),
            data: (items) => AbsorbPointer(
              absorbing: busy,
              child: Form(
                key: form,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (busy) const LinearProgressIndicator(),
                      TextFormField(
                        controller: title,
                        decoration: InputDecoration(labelText: l.docsTitleLabel, errorText: error('title')),
                        validator: (v) =>
                            v == null || v.trim().isEmpty || v.trim().runes.length > 128 ? l.docsInvalidTitle : null,
                      ),
                      ListTile(
                        title: Text(l.docsCreated),
                        subtitle: Text(formatDate(context, date)),
                        trailing: const Icon(Icons.calendar_today_outlined),
                        onTap: () async {
                          final result = await pickDate(context, date);
                          if (result != null && mounted) setState(() => date = result);
                        },
                      ),
                      errorLabel('created'),
                      suggestions(items),
                      for (final kind in [
                        LabelKind.correspondent,
                        LabelKind.documentType,
                        LabelKind.storagePath,
                        LabelKind.tag,
                      ])
                        picker(items, kind),
                      if (ref.watch(appSettingsProvider).removeInboxTagsOnSave &&
                          labels[LabelKind.tag]!.intersection(items.inboxTagIds).isNotEmpty)
                        Text(l.docsRemoveInbox),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: asn,
                        keyboardType: TextInputType.number,
                        validator: (v) => validAsn(v ?? '') ? null : l.docsAsnInvalid,
                        decoration: InputDecoration(
                          labelText: l.docsAsn,
                          errorText: error('archive_serial_number'),
                          suffixIcon: TextButton(onPressed: next, child: Text(l.docsNextAsn)),
                        ),
                      ),
                      custom(items),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
