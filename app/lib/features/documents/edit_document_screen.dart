import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/accounts/session.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/api/models.dart';
import '../../../core/data/repository.dart';
import '../../../core/widgets/common.dart';
import '../../../core/theme/app_theme.dart' show parseHexColor;
import 'custom_field_utils.dart';

class EditDocumentScreen extends ConsumerStatefulWidget {
  const EditDocumentScreen({super.key, required this.documentId});

  final int documentId;

  @override
  ConsumerState<EditDocumentScreen> createState() => _EditDocumentScreenState();
}

class _EditDocumentScreenState extends ConsumerState<EditDocumentScreen> {
  late Document _doc;
  late TextEditingController _titleCtrl;
  late TextEditingController _asnCtrl;
  Label? _correspondent;
  Label? _type;
  Label? _storagePath;
  Set<int> _tags = {};
  bool _saving = false;
  ApiException? _validationError;
  Map<int, String?> _customFieldTexts = {};
  Map<String, dynamic>? _suggestions;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: '');
    _asnCtrl = TextEditingController(text: '');

    // Fetch initial data
    _fetchData();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _asnCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchData() async {
    try {
      final client = ref.read(clientProvider);
      final doc = await client.document(widget.documentId);
      final lookup = await ref.read(lookupProvider.future);
      final suggestions = await client.suggestions(widget.documentId).catchError((_) => <String, dynamic>{});

      setState(() {
        _doc = doc;
        _titleCtrl.text = doc.title;
        _asnCtrl.text = (doc.archiveSerialNumber)?.toString() ?? '';
        if (doc.correspondent != null) _correspondent = lookup.correspondents[doc.correspondent];
        if (doc.documentType != null) _type = lookup.documentTypes[doc.documentType];
        if (doc.storagePath != null) _storagePath = lookup.storagePaths[doc.storagePath];
        _tags = doc.tags.toSet();
        _suggestions = suggestions;
      });
    } on ApiException catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _validationError = null;
    });

    final changes = <String, dynamic>{};
    if (_titleCtrl.text.trim() != _doc.title) changes['title'] = _titleCtrl.text.trim();
    if (_asnCtrl.text.isNotEmpty && int.tryParse(_asnCtrl.text) != _doc.archiveSerialNumber) {
      changes['archive_serial_number'] = int.parse(_asnCtrl.text);
    }
    if (_correspondent != null && _correspondent!.id != _doc.correspondent) changes['correspondent'] = _correspondent!.id;
    if (_correspondent == null && _doc.correspondent != null) changes['correspondent'] = null;
    if (_type != null && _type!.id != _doc.documentType) changes['document_type'] = _type!.id;
    if (_type == null && _doc.documentType != null) changes['document_type'] = null;
    if (_storagePath != null && _storagePath!.id != _doc.storagePath) changes['storage_path'] = _storagePath!.id;
    if (_storagePath == null && _doc.storagePath != null) changes['storage_path'] = null;

    try {
      final result = await ref.read(clientProvider).updateDocument(widget.documentId, changes);
      invalidateMetadata(ref.invalidate);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (e.kind == ApiErrorKind.validation) {
        setState(() => _validationError = e);
      } else {
        if (mounted) showErrorSnack(context, e);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _nextAsn() {
    ref.read(clientProvider).nextAsn().then((asn) {
      if (asn != null) setState(() => _asnCtrl.text = asn.toString());
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lookup = ref.watch(lookupProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l.docsEditTitle),
        actions: [
          if (_saving) const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator(strokeWidth: 2))
          else FilledButton(onPressed: _save, child: Text(l.actionSave)),
        ],
      ),
      body: _doc.id == 0
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _titleCtrl,
                    decoration: InputDecoration(
                      labelText: l.docsTitleLabel,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      errorText: _validationError != null && _validationError!.fieldErrors.containsKey('title')
                          ? _validationError!.firstMessage
                          : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _asnCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'ASN',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(onPressed: _nextAsn, child: Text(l.docsNextAsn)),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Correspondent / Type / Storage path row
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<Label>(
                          value: _correspondent,
                          hint: Text(l.docsCorrespondent),
                          items: lookup.maybeWhen(data: (c) => c.correspondents.values.map((v) => DropdownMenuItem(value: v, child: Text(v.name))).toList(), orElse: () => const []),
                          onChanged: (v) => setState(() => _correspondent = v),
                          decoration: const InputDecoration(border: OutlineInputBorder()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<Label>(
                          value: _type,
                          hint: Text(l.docsType),
                          items: lookup.maybeWhen(data: (c) => c.documentTypes.values.map((v) => DropdownMenuItem(value: v, child: Text(v.name))).toList(), orElse: () => const []),
                          onChanged: (v) => setState(() => _type = v),
                          decoration: const InputDecoration(border: OutlineInputBorder()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<Label>(
                          value: _storagePath,
                          hint: Text(l.docsStoragePath),
                          items: lookup.maybeWhen(data: (c) => c.storagePaths.values.map((v) => DropdownMenuItem(value: v, child: Text(v.name ?? ''))).toList(), orElse: () => const []),
                          onChanged: (v) => setState(() => _storagePath = v),
                          decoration: const InputDecoration(border: OutlineInputBorder()),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Tags
                  Text(l.docsTagLabel, style: context.text.titleMedium),
                  const SizedBox(height: 4),
                  lookup.maybeWhen(
                    data: (lkp) => Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final tag in lkp.tags.values.where((t) => _tags.contains(t.id)))
                          InputChip(
                            label: Text(tag.name),
                            deleteIcon: const Icon(Icons.close, size: 18),
                            onDeleted: () => setState(() => _tags.remove(tag.id)),
                            avatar: tag.color != null ? Container(width: 12, height: 12, decoration: BoxDecoration(color: _parseHexColor(tag.color!), shape: BoxShape.circle)) : null,
                          ),
                        PopupMenuButton<String>(
                          icon: const Icon(Icons.add),
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 'new', child: Text(l.docsCreateTag)),
                            ...lkp.tags.values.where((t) => !_tags.contains(t.id)).map((t) => PopupMenuItem(value: 'add_${t.id}', child: Text(t.name))),
                          ],
                          onSelected: (v) {
                            if (v.startsWith('add_')) {
                              final id = int.tryParse(v.substring(4));
                              if (id != null) setState(() => _tags.add(id));
                            }
                          },
                        ),
                      ],
                    ),
                    orElse: () => const Center(child: CircularProgressIndicator()),
                  ),
                  if (_suggestions != null && _suggestions!['tags'] != null) ...[
                    const SizedBox(height: 8),
                    Text(l.docsSuggestions, style: context.text.bodySmall),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: (_suggestions!['tags'] as List).take(5).map((item) {
                        return InkWell(
                          onTap: () {
                            final id = int.tryParse('$item');
                            if (id != null && !_tags.contains(id)) setState(() => _tags.add(id));
                          },
                          child: Chip(label: Text('$item'), visualDensity: VisualDensity.compact),
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 16),

                  // Custom fields editor
                  Text(l.docsCustomFields, style: context.text.titleMedium),
                  const SizedBox(height: 8),
                  ref.watch(customFieldsProvider).maybeWhen(
                    data: (cf) => Column(
                      children: cf.data.map((field) {
                        return ListTile(
                          title: Text(field.name),
                          subtitle: Text(_customFieldTexts[field.id] ?? formatCustomFieldValue(field, null)),
                          trailing: IconButton(
                            icon: const Icon(Icons.edit),
                            onPressed: () => _editCustomField(field),
                          ),
                        );
                      }).toList(),
                    ),
                    orElse: () => const SizedBox.shrink(),
                  ),
                  const SizedBox(height: 24),

                  // Validation errors
                  if (_validationError != null) ...[
                    Card(
                      color: context.colors.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Validation errors:', style: context.text.labelLarge?.copyWith(color: context.colors.onErrorContainer)),
                            for (final entry in (_validationError?.fieldErrors ?? {}).entries)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text('${entry.key}: ${entry.value}', style: context.text.bodySmall?.copyWith(color: context.colors.onErrorContainer)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  void _editCustomField(CustomField field) {
    showDialog(
      context: context,
      builder: (ctx) {
        final textCtrl = TextEditingController(text: _customFieldTexts[field.id] ?? '');
        return AlertDialog(
          title: Text(field.name),
          content: _buildFieldEditor(ctx, field, textCtrl),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.l10n.actionCancel)),
            FilledButton(
              onPressed: () {
                setState(() => _customFieldTexts[field.id] = textCtrl.text);
                Navigator.pop(ctx);
              },
              child: Text(context.l10n.actionOk),
            ),
          ],
        );
      },
    );
  }

  Widget _buildFieldEditor(BuildContext ctx, CustomField field, TextEditingController ctrl) {
    switch (field.dataType) {
      case CustomFieldType.select:
        return DropdownButtonFormField<String>(
          value: ctrl.text.isEmpty ? null : ctrl.text,
          items: field.selectOptions.map((o) => DropdownMenuItem(value: o.id, child: Text(o.label))).toList(),
          onChanged: (v) => ctrl.text = v ?? '',
          decoration: const InputDecoration(border: OutlineInputBorder()),
        );
      case CustomFieldType.boolean:
        return SwitchListTile(
          title: Text(ctrl.text),
          value: ctrl.text.toLowerCase() == 'true' || ctrl.text == '1',
          onChanged: (v) => ctrl.text = v ? 'true' : 'false',
        );
      case CustomFieldType.date:
        return TextFormField(
          controller: ctrl,
          decoration: const InputDecoration(border: OutlineInputBorder()),
          onTap: () async {
            final picked = await showDatePicker(context: ctx, initialDate: DateTime.now(), firstDate: DateTime(2000), lastDate: DateTime(2100));
            if (picked != null) ctrl.text = picked.toIso8601String().substring(0, 10);
          },
        );
      case CustomFieldType.monetary:
        return TextFormField(controller: ctrl, decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'EUR12.50'));
      case CustomFieldType.integer:
      case CustomFieldType.float:
        return TextFormField(controller: ctrl, keyboardType: TextInputType.number, decoration: const InputDecoration(border: OutlineInputBorder()));
      case CustomFieldType.url:
        return TextFormField(controller: ctrl, decoration: const InputDecoration(border: OutlineInputBorder()));
      default:
        return TextField(controller: ctrl, maxLines: field.dataType == CustomFieldType.longtext ? 5 : 1, decoration: const InputDecoration(border: OutlineInputBorder()));
    }
  }
}
