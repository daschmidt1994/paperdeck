import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import 'upload_queue.dart';

class UploadForm extends ConsumerStatefulWidget {
  const UploadForm({super.key, required this.files});
  final List<UploadFile> files;

  @override
  ConsumerState<UploadForm> createState() => _UploadFormState();
}

class _UploadFormState extends ConsumerState<UploadForm> {
  final _form = GlobalKey<FormState>();
  final _asn = TextEditingController();
  bool get _multiple => widget.files.length > 1;
  late final _title = TextEditingController(text: _multiple ? '' : widget.files.single.title);
  final _labels = <LabelKind, int>{};
  final _tags = <int>{};
  final _values = <int, Object>{};
  DateTime? _created;
  bool _fetching = false;

  @override
  void dispose() {
    _title.dispose();
    _asn.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    setState(() => _fetching = true);
    try {
      final value = await ref.read(clientProvider).nextAsn();
      if (!mounted) return;
      if (value == null) {
        showSnack(context, context.l10n.errorUnknown);
      } else {
        _asn.text = '$value';
      }
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final title = _title.text.trim();
    Navigator.pop(
      context,
      UploadMetadata(
        title: title.isEmpty ? null : title,
        created: _created,
        correspondent: _labels[LabelKind.correspondent],
        documentType: _labels[LabelKind.documentType],
        storagePath: _labels[LabelKind.storagePath],
        tags: _tags.toList(),
        archiveSerialNumber: int.tryParse(_asn.text),
        customFields: Map.of(_values),
      ),
    );
  }

  Widget _metadata<T>(
    AsyncValue<Cached<List<T>>> result,
    String name,
    VoidCallback retry,
    Widget Function(List<T>) build,
  ) {
    final cached = result.value;
    if (cached != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cached.fromCache) OfflineBanner(updatedAt: cached.updatedAt),
          if (cached.data.isNotEmpty) build(cached.data),
        ],
      );
    }
    if (result.hasError) {
      return ListTile(
        title: Text(name),
        subtitle: Text(errorMessage(context, result.error!)),
        trailing: IconButton(onPressed: retry, tooltip: context.l10n.actionRetry, icon: const Icon(Icons.refresh)),
      );
    }
    return const LinearProgressIndicator();
  }

  Widget _selector(LabelKind kind, String title, IconData icon) {
    final provider = labelsProvider(kind);
    final l = context.l10n;
    final multi = kind == LabelKind.tag;
    return _metadata(ref.watch(provider), title, () => ref.invalidate(provider), (labels) {
      final selected = multi ? _tags : {?_labels[kind]};
      final names = labels.where((item) => selected.contains(item.id)).map((item) => item.name).join(', ');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(names.isEmpty ? l.uploadAutomatic : names, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final result = await showModalBottomSheet<Set<int>>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) => _LabelPicker(title: title, labels: labels, initial: selected, multi: multi),
              );
              if (result == null || !mounted) return;
              setState(() {
                if (multi) {
                  _tags
                    ..clear()
                    ..addAll(result);
                } else if (result.isEmpty) {
                  _labels.remove(kind);
                } else {
                  _labels[kind] = result.single;
                }
              });
            },
          ),
          if (multi)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final tag in labels.where((t) => t.isInboxTag))
                    FilterChip(
                      avatar: const Icon(Icons.inbox_outlined, size: 16),
                      tooltip: l.uploadInbox,
                      label: Text(tag.name),
                      selected: _tags.contains(tag.id),
                      onSelected: (value) => setState(() {
                        if (value) {
                          _tags.add(tag.id);
                        } else {
                          _tags.remove(tag.id);
                        }
                      }),
                    ),
                ],
              ),
            ),
        ],
      );
    });
  }

  Widget _custom(CustomField field) {
    final l = context.l10n;
    final type = field.dataType;
    final name = field.name;
    final value = _values[field.id];
    void update(Object? v) {
      if (v == null) {
        _values.remove(field.id);
      } else {
        _values[field.id] = v;
      }
    }

    if (type == CustomFieldType.date) {
      return _DateField(
        label: name,
        date: DateTime.tryParse('$value'),
        changed: (d) => setState(() => update(d == null ? null : ymd(d))),
      );
    }
    if (type == CustomFieldType.boolean || type == CustomFieldType.select) {
      return DropdownButtonFormField<Object>(
        isExpanded: true,
        initialValue: value,
        decoration: InputDecoration(labelText: name),
        items: [
          const DropdownMenuItem(value: null, child: Text('—')),
          if (type == CustomFieldType.boolean) ...[
            DropdownMenuItem(value: true, child: Text(l.uploadYes)),
            DropdownMenuItem(value: false, child: Text(l.uploadNo)),
          ] else
            for (final option in field.selectOptions)
              DropdownMenuItem(
                value: option.id,
                child: Text(option.label, overflow: TextOverflow.ellipsis),
              ),
        ],
        onChanged: update,
      );
    }
    return TextFormField(
      initialValue: value?.toString(),
      maxLines: type == CustomFieldType.longtext ? 3 : 1,
      decoration: InputDecoration(
        labelText: name,
        hintText: switch (type) {
          CustomFieldType.documentlink => l.uploadLinks,
          CustomFieldType.monetary => l.uploadMoney,
          _ => null,
        },
      ),
      keyboardType: switch (type) {
        CustomFieldType.integer => const TextInputType.numberWithOptions(signed: true),
        CustomFieldType.float => const TextInputType.numberWithOptions(decimal: true, signed: true),
        CustomFieldType.url => TextInputType.url,
        CustomFieldType.longtext => TextInputType.multiline,
        _ => TextInputType.text,
      },
      validator: (s) => s == null || s.trim().isEmpty || _parse(field, s.trim()) != null ? null : l.errorValidation,
      onChanged: (s) => update(_parse(field, s.trim())),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(_multiple ? l.uploadForm : l.uploadFile)),
      body: SafeArea(
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                if (_multiple) ...[
                  Text(l.uploadShared, style: context.text.titleSmall),
                  Text(widget.files.map((f) => f.name).join(', '), maxLines: 3, overflow: TextOverflow.ellipsis),
                ],
                TextFormField(
                  controller: _title,
                  decoration: InputDecoration(labelText: l.uploadTitle, helperText: _multiple ? l.uploadDefault : null),
                ),
                Card(
                  child: Column(
                    children: [
                      _DateField(
                        label: l.uploadCreated,
                        date: _created,
                        changed: (date) => setState(() => _created = date),
                      ),
                      _selector(LabelKind.correspondent, l.uploadCorrespondent, Icons.person_outline),
                      _selector(LabelKind.documentType, l.uploadType, Icons.description_outlined),
                      _selector(LabelKind.storagePath, l.uploadPath, Icons.folder_outlined),
                      _selector(LabelKind.tag, l.uploadTags, Icons.sell_outlined),
                    ],
                  ),
                ),
                if (_multiple)
                  Text(l.uploadBatchAsn, style: context.text.bodySmall)
                else
                  TextFormField(
                    controller: _asn,
                    keyboardType: TextInputType.number,
                    enabled: !_fetching,
                    decoration: InputDecoration(
                      labelText: l.uploadAsn,
                      suffixIcon: _fetching
                          ? const Center(widthFactor: 1, child: CircularProgressIndicator.adaptive())
                          : IconButton(
                              tooltip: l.uploadNext,
                              onPressed: _next,
                              icon: const Icon(Icons.auto_awesome_outlined),
                            ),
                    ),
                    validator: (s) {
                      if (s == null || s.isEmpty) return null;
                      final n = int.tryParse(s);
                      return n != null && n >= 0 && n <= 4294967295 ? null : l.errorValidation;
                    },
                  ),
                _metadata(
                  ref.watch(customFieldsProvider),
                  l.uploadFields,
                  () => ref.invalidate(customFieldsProvider),
                  (fields) => Card(
                    child: ExpansionTile(
                      maintainState: true,
                      title: Text(l.uploadFields),
                      leading: const Icon(Icons.tune),
                      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      children: [
                        for (final field in fields)
                          Padding(
                            key: ValueKey(field.id),
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: _custom(field),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            onPressed: _fetching ? null : _save,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: Text(l.uploadSend),
          ),
        ),
      ),
    );
  }
}

Object? _parse(CustomField field, String text) {
  if (text.isEmpty) return null;
  switch (field.dataType) {
    case CustomFieldType.integer:
      return int.tryParse(text);
    case CustomFieldType.float:
      final n = double.tryParse(text.replaceAll(',', '.'));
      return n != null && n.isFinite ? n : null;
    case CustomFieldType.documentlink:
      final ids = text.split(',').map((part) => int.tryParse(part.trim())).toList();
      return ids.every((id) => id != null && id > 0) ? ids.cast<int>() : null;
    case CustomFieldType.monetary:
      final match = RegExp(r'^([A-Z]{3})?\s*(-?\d+)(?:[.,](\d{1,2}))?$').firstMatch(text.toUpperCase());
      if (match == null) return null;
      final currency = match[1] ?? field.defaultCurrency;
      if (currency == null || currency.isEmpty) return null;
      return '$currency${match[2]}.${(match[3] ?? '').padRight(2, '0')}';
    case CustomFieldType.url:
      final uri = Uri.tryParse(text);
      return uri != null && uri.hasScheme && uri.host.isNotEmpty ? text : null;
    default:
      return text;
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.label, required this.date, required this.changed});
  final String label;
  final DateTime? date;
  final ValueChanged<DateTime?> changed;
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.calendar_today_outlined),
    title: Text(label),
    subtitle: date == null ? null : Text(MaterialLocalizations.of(context).formatMediumDate(date!)),
    trailing: date == null
        ? const Icon(Icons.chevron_right)
        : IconButton(tooltip: context.l10n.actionReset, icon: const Icon(Icons.clear), onPressed: () => changed(null)),
    onTap: () async {
      final result = await showDatePicker(
        context: context,
        initialDate: date ?? DateTime.now(),
        firstDate: DateTime(1),
        lastDate: DateTime(9999, 12, 31),
      );
      if (context.mounted && result != null) changed(result);
    },
  );
}

class _LabelPicker extends StatefulWidget {
  const _LabelPicker({required this.title, required this.labels, required this.initial, required this.multi});
  final String title;
  final List<Label> labels;
  final Set<int> initial;
  final bool multi;
  @override
  State<_LabelPicker> createState() => _LabelPickerState();
}

class _LabelPickerState extends State<_LabelPicker> {
  late final _selection = widget.initial.toSet();
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final matches = widget.labels.where((e) => e.name.toLowerCase().contains(_query)).toList();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom),
        child: FractionallySizedBox(
          heightFactor: .82,
          child: Column(
            children: [
              TextField(
                decoration: InputDecoration(labelText: widget.title, prefixIcon: const Icon(Icons.search)),
                onChanged: (s) => setState(() => _query = s.trim().toLowerCase()),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: matches.length,
                  itemBuilder: (context, index) {
                    final label = matches[index];
                    if (!widget.multi) {
                      return ListTile(
                        title: Text(label.name),
                        selected: _selection.contains(label.id),
                        onTap: () => Navigator.pop(context, {label.id}),
                      );
                    }
                    return CheckboxListTile(
                      value: _selection.contains(label.id),
                      title: Text(label.name),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          _selection.add(label.id);
                        } else {
                          _selection.remove(label.id);
                        }
                      }),
                    );
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context, <int>{}), child: Text(l.actionReset)),
                  if (widget.multi)
                    FilledButton(onPressed: () => Navigator.pop(context, _selection), child: Text(l.actionApply)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
