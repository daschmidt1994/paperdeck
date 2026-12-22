import '../../core/api/models.dart';
import 'amount.dart';
import 'iban.dart';
import 'payment_settings.dart';

/// The document's `custom_fields` with the confirmed payment data written into the mapped fields, or null when
/// nothing would change. Values follow the field type (monetary `EUR12.34`, float number, text).
List<Map<String, dynamic>>? customFieldsWithPayment({
  required Document doc,
  required Map<int, CustomField> fields,
  required PaymentSettings settings,
  String? iban,
  int? amountCents,
  String? reference,
}) {
  final updates = <int, Object?>{};
  final ibanField = fields[settings.ibanField];
  if (ibanField != null && iban != null && iban.isNotEmpty) updates[ibanField.id] = Iban.format(iban);
  final amountField = fields[settings.amountField];
  if (amountField != null && amountCents != null) {
    final value = switch (amountField.dataType) {
      CustomFieldType.monetary => 'EUR${formatAmountCents(amountCents)}',
      CustomFieldType.float => amountCents / 100,
      CustomFieldType.integer => amountCents % 100 == 0 ? amountCents ~/ 100 : null,
      CustomFieldType.string || CustomFieldType.longtext => formatAmountCents(amountCents),
      _ => null,
    };
    if (value != null) updates[amountField.id] = value;
  }
  final referenceField = fields[settings.referenceField];
  if (referenceField != null && reference != null && reference.trim().isNotEmpty) {
    updates[referenceField.id] = reference.trim();
  }
  final current = {for (final c in doc.customFields) c.field: c.value};
  updates.removeWhere((id, value) => current[id] == value);
  if (updates.isEmpty) return null;
  return [
    for (final c in doc.customFields)
      CustomFieldValue(field: c.field, value: updates.containsKey(c.field) ? updates[c.field] : c.value).toJson(),
    for (final e in updates.entries)
      if (!current.containsKey(e.key)) CustomFieldValue(field: e.key, value: e.value).toJson(),
  ];
}
