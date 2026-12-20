import '../../core/api/models.dart';

String formatCustomFieldValue(
  CustomField field,
  Object? value, {
  String Function(bool)? booleanLabel,
  String Function(DateTime)? dateLabel,
}) {
  if (value == null || value == '') return '';
  switch (field.dataType) {
    case CustomFieldType.monetary:
      return _money(field, '$value') ?? '$value';
    case CustomFieldType.date:
      final date = DateTime.tryParse('$value');
      return date == null ? '$value' : (dateLabel ?? ymd)(date);
    case CustomFieldType.boolean:
      final flag = parseCustomFieldValueText(field, '$value');
      if (flag is bool && booleanLabel != null) return booleanLabel(flag);
      return '$value';
    case CustomFieldType.select:
      for (final option in field.selectOptions) {
        if (option.id == '$value') return option.label;
      }
      return '$value';
    case CustomFieldType.documentlink:
      final links = value is List ? value : [value];
      return links.map((id) => '#$id').join(', ');
    default:
      return '$value';
  }
}

// Work with digits so that rounding and binary floating point never alter an amount.
String? _money(CustomField field, String text) {
  final match = RegExp(r'^([a-zA-Z]{3})?\s*(-?\d+)(?:[.,](\d{1,2}))?$')
      .firstMatch(text);
  if (match == null) return null;
  final currency = (match[1] ?? field.defaultCurrency ?? 'EUR').toUpperCase();
  return '$currency${match[2]}.${(match[3] ?? '').padRight(2, '0')}';
}

/// Null means an empty value or invalid input. The form distinguishes these before saving.
Object? parseCustomFieldValueText(CustomField field, String text) {
  final raw = text.trim();
  if (raw.isEmpty) return null;
  switch (field.dataType) {
    case CustomFieldType.monetary:
      return _money(field, raw);
    case CustomFieldType.integer:
      return int.tryParse(raw, radix: 10);
    case CustomFieldType.float:
      final number = double.tryParse(raw.replaceAll(',', '.'));
      return number != null && number.isFinite ? number : null;
    case CustomFieldType.url:
      final url = Uri.tryParse(raw);
      return url != null &&
              ['http', 'https'].contains(url.scheme) &&
              url.host.isNotEmpty
          ? raw
          : null;
    case CustomFieldType.boolean:
      return switch (raw.toLowerCase()) {
        'true' || '1' || 'yes' => true,
        'false' || '0' || 'no' => false,
        _ => null,
      };
    case CustomFieldType.date:
      final date = DateTime.tryParse(raw);
      return date != null && ymd(date) == raw ? raw : null;
    case CustomFieldType.select:
      final options = field.selectOptions;
      final option =
          options.where((o) => o.id == raw).firstOrNull ??
          options
              .where((o) => o.label.toLowerCase() == raw.toLowerCase())
              .firstOrNull;
      if (option == null) return null;
      final items = field.extraData['select_options'] as List;
      return items.first is String ? int.parse(option.id) : option.id;
    case CustomFieldType.documentlink:
      final ids = raw
          .split(',')
          .map((part) => int.tryParse(part.trim()))
          .toList();
      return ids.every((id) => id != null && id > 0)
          ? ids.cast<int>().toSet().toList()
          : null;
    case CustomFieldType.string:
    case CustomFieldType.longtext:
      return text;
  }
}

bool validAsn(String raw) {
  final number = int.tryParse(raw.trim(), radix: 10);
  return raw.trim().isEmpty ||
      (number != null && number >= 0 && number <= 4294967295);
}
