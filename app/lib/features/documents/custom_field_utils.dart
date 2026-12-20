/// Utility functions for formatting and parsing CustomField values per data type.

import '../../../core/api/models.dart';

/// Formats a custom field value for display (details screen).
String formatCustomFieldValue(CustomField field, Object? value) {
  if (value == null || value == '') return '';
  switch (field.dataType) {
    case CustomFieldType.monetary:
      final raw = value.toString();
      String currency;
      String amountStr;
      final currencyMatch = RegExp(r'(EUR|USD|GBP|CHF|JPY|CAD|AUD|CNY)').firstMatch(raw);
      final stripped = raw.replaceAll(RegExp(r'[A-Za-z]+'), '').trim();
      currency = currencyMatch?.group(1) ?? field.defaultCurrency ?? 'EUR';
      amountStr = stripped.isEmpty ? raw : stripped;
      final amount = double.tryParse(amountStr) ?? 0.0;
      return '${currency}${amount.toStringAsFixed(2)}';
    case CustomFieldType.url:
      return value.toString();
    case CustomFieldType.date:
      final d = DateTime.tryParse(value.toString());
      return d != null ? '${d.day}.${d.month}.${d.year}' : '$value';
    case CustomFieldType.boolean:
      return value == true ? 'Yes' : 'No';
    case CustomFieldType.integer:
      return '${(value is num) ? value.toInt() : value}';
    case CustomFieldType.float:
      return '${(value is num) ? value.toDouble() : value}';
    case CustomFieldType.select:
      final options = field.selectOptions;
      if (options.isNotEmpty && options.length <= 50) {
        for (final opt in options) {
          if (opt.id == value.toString()) return opt.label;
        }
        return '$value';
      }
      final idx = int.tryParse('$value');
      if (idx != null && idx >= 0 && idx < options.length) return options[idx].label;
      return '$value';
    case CustomFieldType.documentlink:
      final s = value.toString();
      if (s.startsWith('document://')) {
        final id = int.tryParse(s.substring('document://'.length));
        if (id != null) return 'Document #$id';
      }
      return 'Document $value';
    case CustomFieldType.longtext:
    case CustomFieldType.string:
      return value.toString();
  }
}

/// Parses formatted text back into a value suitable for sending to the API.
Object? parseCustomFieldValueText(CustomField field, String text) {
  if (text.trim().isEmpty) return null;
  switch (field.dataType) {
    case CustomFieldType.monetary:
      return text.trim();
    case CustomFieldType.date:
      return text.trim();
    case CustomFieldType.boolean:
      return text.toLowerCase() == 'true' || text == '1' || text == 'yes';
    case CustomFieldType.integer:
      return int.tryParse(text);
    case CustomFieldType.float:
      return double.tryParse(text);
    case CustomFieldType.select:
      final options = field.selectOptions;
      if (options.isNotEmpty) {
        for (final opt in options) {
          if (opt.label.toLowerCase() == text.toLowerCase()) return opt.id;
          if (opt.id == text) return opt.id;
        }
        return text;
      }
      return int.tryParse(text);
    default:
      return text.trim();
  }
}
