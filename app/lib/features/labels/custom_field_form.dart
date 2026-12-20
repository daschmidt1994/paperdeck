import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import '../../l10n/gen/app_localizations.dart';
import 'labels_providers.dart';

/// Create/edit dialog for a custom field.
class CustomFieldFormDialog extends ConsumerStatefulWidget {
  const CustomFieldFormDialog({
    super.key,
    required this.field,
    required this.onSubmit,
  });

  final CustomField? field; // null for create
  final Future<void> Function(CustomField data) onSubmit;

  @override
  ConsumerState<CustomFieldFormDialog> createState() => _CustomFieldFormDialogState();
}

class _CustomFieldFormDialogState extends ConsumerState<CustomFieldFormDialog> {
  late String _name;
  late CustomFieldType _dataType;
  final _formKey = GlobalKey<FormState>();
  final _options = <String>[]; // editable option list for select fields
  final _defaultCurrency = TextEditingController(text: 'EUR');

  @override
  void initState() {
    super.initState();
    _name = widget.field?.name ?? '';
    _dataType = widget.field?.dataType ?? CustomFieldType.string;
    if (widget.field != null) {
      _options.addAll(widget.field!.selectOptions.map((o) => o.label));
      if (_dataType == CustomFieldType.monetary) {
        _defaultCurrency.text = widget.field!.defaultCurrency ?? 'EUR';
      }
    }
  }

  @override
  void dispose() {
    _defaultCurrency.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final isEdit = widget.field != null;

    return AlertDialog(
      title: Text(isEdit ? l.labelsEdit : l.labelsCreate),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Name
              TextFormField(
                decoration: const InputDecoration(labelText: 'Name'),
                initialValue: _name,
                onChanged: (v) => setState(() => _name = v),
                validator: (v) => v == null || v.trim().isEmpty ? l.labelsValidationNameRequired : null,
              ),
              const SizedBox(height: 12),

              // Data type
              DropdownButtonFormField<CustomFieldType>(
                decoration: const InputDecoration(labelText: 'Data type'),
                value: _dataType,
                items: CustomFieldType.values.map((t) => DropdownMenuItem(
                  value: t,
                  child: Text(_dataTypeLabel(l, t)),
                )).toList(),
                onChanged: (v) => setState(() => _dataType = v!),
              ),
              const SizedBox(height: 12),

              // Select options
              if (_dataType == CustomFieldType.select) ...[
                Text(l.labelsCustomFieldOptions, style: context.text.labelMedium),
                const SizedBox(height: 8),
                for (var i = 0; i < _options.length; i++)
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          decoration: const InputDecoration(border: OutlineInputBorder()),
                          initialValue: _options[i],
                          onChanged: (v) => _options[i] = v,
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.delete, size: 20),
                        onPressed: () => setState(() => _options.removeAt(i)),
                      ),
                    ],
                  ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => setState(() => _options.add('')),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(l.labelsCustomFieldAddOption),
                ),
              ],

              // Default currency for monetary fields
              if (_dataType == CustomFieldType.monetary) ...[
                const SizedBox(height: 12),
                TextFormField(
                  decoration: const InputDecoration(labelText: 'labelsCustomFieldDefaultCurrency'),
                  controller: _defaultCurrency,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.actionCancel),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(l.actionSave),
        ),
      ],
    );
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final extraData = <String, dynamic>{};
    if (_dataType == CustomFieldType.select) {
      extraData['select_options'] = _options.where((o) => o.isNotEmpty).toList();
    } else if (_dataType == CustomFieldType.monetary) {
      extraData['default_currency'] = _defaultCurrency.text.trim().toUpperCase();
    }
    final field = CustomField(
      id: widget.field?.id ?? 0,
      name: _name.trim(),
      dataType: _dataType,
      extraData: extraData,
      documentCount: widget.field?.documentCount ?? 0,
    );
    widget.onSubmit(field);
  }

  String _dataTypeLabel(AppLocalizations l, CustomFieldType t) {
    return switch (t) {
      CustomFieldType.string => l.labelsCustomFieldString,
      CustomFieldType.url => l.labelsCustomFieldUrl,
      CustomFieldType.date => l.labelsCustomFieldDate,
      CustomFieldType.boolean => l.labelsCustomFieldBoolean,
      CustomFieldType.integer => l.labelsCustomFieldInteger,
      CustomFieldType.float => l.labelsCustomFieldFloat,
      CustomFieldType.monetary => l.labelsCustomFieldMonetary,
      CustomFieldType.documentlink => l.labelsCustomFieldDocumentLink,
      CustomFieldType.select => l.labelsCustomFieldSelect,
      CustomFieldType.longtext => l.labelsCustomFieldLongText,
    };
  }
}
