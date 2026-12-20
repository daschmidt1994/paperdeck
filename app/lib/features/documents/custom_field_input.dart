import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/api/document_query.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import 'custom_field_utils.dart';
import 'document_results.dart';
import 'pickers.dart';

String customLabel(BuildContext context, CustomField field, Object? value) => formatCustomFieldValue(
  field,
  value,
  booleanLabel: (v) => v ? context.l10n.docsYes : context.l10n.docsNo,
  dateLabel: (d) => formatDate(context, d),
);

class CustomFieldInput extends StatelessWidget {
  const CustomFieldInput({
    super.key,
    required this.field,
    required this.value,
    required this.onChanged,
    required this.documentId,
  });
  final int documentId;
  final CustomField field;
  final Object? value;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final type = field.dataType;
    Widget choice(VoidCallback select) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(field.name),
      subtitle: Text(value == null ? l.docsNone : customLabel(context, field, value)),
      trailing: value == null
          ? const Icon(Icons.chevron_right)
          : IconButton(tooltip: l.docsClear, icon: const Icon(Icons.clear), onPressed: () => onChanged(null)),
      onTap: select,
    );
    switch (type) {
      case CustomFieldType.date:
        return choice(() async {
          final date = await pickDate(context, DateTime.tryParse('$value'));
          if (date != null && context.mounted) onChanged(ymd(date));
        });
      case CustomFieldType.boolean:
        return choice(() async {
          final result = await pickItems(context, field.name, {1: l.docsYes, 0: l.docsNo}, initial: ifBool(value));
          if (result != null && context.mounted) onChanged(result.contains(1));
        });
      case CustomFieldType.select:
        return choice(() async {
          final options = field.selectOptions;
          final result = await pickItems(
            context,
            field.name,
            {for (final (i, o) in options.indexed) i: o.label},
            initial: {
              for (final (i, o) in options.indexed)
                if (o.id == '$value') i,
            },
          );
          if (result != null && context.mounted) onChanged(parseCustomFieldValueText(field, options[result.single].id));
        });
      case CustomFieldType.documentlink:
        return choice(() async {
          final ids = await documentSheet<List<int>>(
            context,
            _Links(documentId: documentId, initial: value is List ? (value as List).whereType<int>().toSet() : <int>{}),
          );
          if (ids != null && context.mounted) onChanged(ids);
        });
      default:
        final long = type == CustomFieldType.longtext;
        return TextFormField(
          initialValue: value?.toString() ?? '',
          minLines: long ? 3 : 1,
          maxLines: long ? null : 1,
          decoration: InputDecoration(
            labelText: field.name,
            helperText: type == CustomFieldType.monetary ? l.docsMoney : null,
          ),
          keyboardType: switch (type) {
            CustomFieldType.integer || CustomFieldType.float => TextInputType.numberWithOptions(
              decimal: type == CustomFieldType.float,
              signed: true,
            ),
            CustomFieldType.url => TextInputType.url,
            CustomFieldType.longtext => TextInputType.multiline,
            _ => TextInputType.text,
          },
          validator: (v) => v != null && v.trim().isNotEmpty && parseCustomFieldValueText(field, v) == null
              ? l.errorValidation
              : null,
          onChanged: (text) => onChanged(parseCustomFieldValueText(field, text)),
        );
    }
  }

  Set<int> ifBool(Object? v) => v == null ? {} : {v == true ? 1 : 0};
}

class _Links extends StatefulWidget {
  const _Links({required this.documentId, required this.initial});
  final int documentId;
  final Set<int> initial;
  @override
  State<_Links> createState() => _LinksState();
}

class _LinksState extends State<_Links> {
  late final ids = widget.initial;
  String text = '';
  Timer? timer;
  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(hintText: l.docsLink, prefixIcon: const Icon(Icons.search)),
                  onChanged: (v) {
                    timer?.cancel();
                    timer = Timer(const Duration(milliseconds: 330), () => setState(() => text = v.trim()));
                  },
                ),
              ),
              TextButton(onPressed: () => Navigator.pop(context, ids.toList()), child: Text(l.actionApply)),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final id in ids) InputChip(label: Text('#$id'), onDeleted: () => setState(() => ids.remove(id))),
            ],
          ),
        ),
        Expanded(
          child: DocumentResults(
            query: DocumentQuery(text: text),
            hero: false,
            mode: DocumentViewMode.compact,
            selected: ids,
            onTap: (doc) {
              if (doc.id == widget.documentId) {
                showSnack(context, l.errorValidation);
                return;
              }
              setState(() {
                if (!ids.remove(doc.id)) ids.add(doc.id);
              });
            },
          ),
        ),
      ],
    );
  }
}
