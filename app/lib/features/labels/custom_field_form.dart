import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/widgets/common.dart';
import 'editor.dart';
import 'labels_providers.dart';

class CustomFieldForm extends ConsumerStatefulWidget {
  const CustomFieldForm({super.key, this.field});

  final CustomField? field;

  @override
  ConsumerState<CustomFieldForm> createState() => _CustomFieldFormState();
}

/// Paperless assigns an ID to a new option. Renaming must preserve the ID
/// referenced by existing documents, even after an earlier row is removed.
class OptionDraft {
  OptionDraft({this.id, this.label = ''});

  final String? id;
  String label;

  Map<String, String> toJson() => {'id': ?id, 'label': label.trim()};
}

class _CustomFieldFormState extends EditorState<CustomFieldForm> {
  @override
  LabelKind? get kind => null;
  @override
  String get title => widget.field == null ? context.l10n.labelsNewField : context.l10n.labelsEditField;
  @override
  String get initialName => widget.field?.name ?? '';

  late var _type = widget.field?.dataType ?? CustomFieldType.string;
  late var _currency = widget.field?.defaultCurrency ?? '';
  late final _options = [
    for (final option in widget.field?.selectOptions ?? <SelectOption>[])
      OptionDraft(id: option.id, label: option.label),
    if (widget.field?.selectOptions.isEmpty ?? true) OptionDraft(),
  ];

  @override
  Map<String, String> validate() {
    final l = context.l10n;
    return {
      'name': ?validateName(l, name),
      if (_type == CustomFieldType.select && _options.any((o) => o.label.trim().isEmpty))
        'extra_data': l.labelsOptionRequired,
      if (_type == CustomFieldType.monetary &&
          _currency.trim().isNotEmpty &&
          !RegExp(r'^[a-zA-Z]{3}$').hasMatch(_currency.trim()))
        'extra_data': l.labelsInvalidCurrency,
    };
  }

  @override
  Future<void> write(PaperlessClient client) async {
    final field = widget.field;
    final extra = {
      ...?field?.extraData,
      if (_type == CustomFieldType.select) 'select_options': _options.map((o) => o.toJson()).toList(),
      if (_type == CustomFieldType.monetary) 'default_currency': _currency.trim().toUpperCase(),
    };
    if (field == null) {
      await client.createCustomField(name.trim(), _type, extraData: extra.isEmpty ? null : extra);
    } else {
      await client.updateCustomField(field.id, name: name.trim(), extraData: extra.isEmpty ? null : extra);
    }
  }

  @override
  List<Widget> fields() {
    final l = context.l10n;
    return [
      DropdownButtonFormField<CustomFieldType>(
        isExpanded: true,
        initialValue: _type,
        decoration: decoration('data_type', l.labelsCustomFieldType),
        items: [
          for (final type in CustomFieldType.values)
            DropdownMenuItem(
              value: type,
              child: Row(
                children: [
                  Icon(type.display(l).$2),
                  const SizedBox(width: 12),
                  Expanded(child: Text(type.display(l).$1)),
                ],
              ),
            ),
        ],
        onChanged: widget.field != null
            ? null
            : (value) => setState(() {
                _type = value!;
                errors
                  ..remove('extra_data')
                  ..remove('data_type');
              }),
      ),
      if (_type == CustomFieldType.select) ...[
        Text(l.labelsCustomFieldOptions, style: context.text.titleMedium),
        for (final option in _options)
          Row(
            key: ObjectKey(option),
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: option.label,
                  decoration: InputDecoration(
                    labelText: l.labelsCustomFieldOption,
                    errorText: errors.containsKey('extra_data') && option.label.trim().isEmpty
                        ? l.labelsOptionRequired
                        : null,
                  ),
                  onChanged: (v) {
                    option.label = v;
                    clearError('extra_data');
                  },
                ),
              ),
              if (_options.length > 1)
                IconButton(
                  tooltip: l.actionDelete,
                  color: context.colors.error,
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => setState(() {
                    _options.remove(option);
                    errors.remove('extra_data');
                  }),
                ),
            ],
          ),
        if (errors['extra_data'] != null && errors['extra_data'] != l.labelsOptionRequired)
          Text(errors['extra_data']!, style: TextStyle(color: context.colors.error)),
        OutlinedButton.icon(
          icon: const Icon(Icons.add),
          label: Text(l.labelsCustomFieldAddOption),
          onPressed: () => setState(() => _options.add(OptionDraft())),
        ),
      ],
      if (_type == CustomFieldType.monetary)
        TextFormField(
          initialValue: _currency,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          decoration: decoration(
            'extra_data',
            l.labelsCustomFieldDefaultCurrency,
          ).copyWith(helperText: l.labelsCurrencyHelp),
          onChanged: (v) {
            _currency = v;
            clearError('extra_data');
          },
        ),
    ];
  }
}
