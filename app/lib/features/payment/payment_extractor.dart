import '../../core/api/models.dart';
import '../documents/custom_field_utils.dart';
import 'amount.dart';
import 'iban.dart';
import 'payment_settings.dart';

enum PaymentField { name, iban, bic, amount, reference, remittance }

enum PaymentSourceKind { customField, ocr, correspondent, title }

/// Where a prefilled value came from; shown as a small hint next to the form field.
class PaymentSource {
  const PaymentSource(this.kind, {this.fieldName});
  final PaymentSourceKind kind;
  final String? fieldName;
}

/// What could be read from a document. Every field may be missing; the user confirms or completes it.
class PaymentDraft {
  const PaymentDraft({
    this.name,
    this.iban,
    this.bic,
    this.amountCents,
    this.reference,
    this.remittance,
    this.ibanCandidates = const [],
    this.sources = const {},
  });

  final String? name;
  final String? iban;
  final String? bic;
  final int? amountCents;

  /// Structured creditor reference (EPC allows either this or [remittance]).
  final String? reference;

  /// Free text, defaults to the reference or the document title.
  final String? remittance;

  /// All valid, not ignored IBANs found in the OCR text (plus the mapped field), best first.
  final List<String> ibanCandidates;
  final Map<PaymentField, PaymentSource> sources;
}

/// Pure functions that read payment data from custom fields, OCR text and the correspondent.
class PaymentExtractor {
  const PaymentExtractor._();

  static PaymentDraft extract({
    required Document doc,
    required Map<int, CustomField> fields,
    required PaymentSettings settings,
    String? content,
    String? correspondent,
  }) {
    final sources = <PaymentField, PaymentSource>{};
    final own = {for (final iban in settings.ownIbans) Iban.normalize(iban)};

    Object? mapped(int? fieldId) =>
        fieldId == null ? null : doc.customFields.where((c) => c.field == fieldId).firstOrNull?.value;
    PaymentSource fromField(int? id) => PaymentSource(PaymentSourceKind.customField, fieldName: fields[id]?.name);

    // 1. mapped custom fields
    String? iban;
    final ibanValue = mapped(settings.ibanField);
    if (ibanValue != null && Iban.isValid('$ibanValue')) {
      iban = Iban.normalize('$ibanValue');
      sources[PaymentField.iban] = fromField(settings.ibanField);
    }
    int? amount;
    final amountField = fields[settings.amountField];
    final amountValue = mapped(settings.amountField);
    if (amountField != null && amountValue != null) {
      amount = amountFromFieldValue(amountField, amountValue);
      if (amount != null) sources[PaymentField.amount] = fromField(settings.amountField);
    }
    String? reference;
    final referenceValue = mapped(settings.referenceField);
    if (referenceValue != null && '$referenceValue'.trim().isNotEmpty) {
      reference = '$referenceValue'.trim();
      sources[PaymentField.reference] = fromField(settings.referenceField);
    }

    // 2. OCR text
    String? bic;
    final text = content ?? doc.content ?? '';
    final candidates = <String>[
      ?iban,
      for (final found in findIbans(text))
        if (!own.contains(found) && found != iban) found,
    ];
    if (iban == null && candidates.isNotEmpty) {
      iban = candidates.first;
      sources[PaymentField.iban] = const PaymentSource(PaymentSourceKind.ocr);
    }
    bic = findBic(text);
    if (bic != null) sources[PaymentField.bic] = const PaymentSource(PaymentSourceKind.ocr);
    if (amount == null) {
      amount = findAmount(text);
      if (amount != null) sources[PaymentField.amount] = const PaymentSource(PaymentSourceKind.ocr);
    }
    if (reference == null) {
      reference = findReference(text);
      if (reference != null) sources[PaymentField.reference] = const PaymentSource(PaymentSourceKind.ocr);
    }

    // 3. correspondent as beneficiary, document title as free text fallback
    final name = correspondent?.trim();
    if (name != null && name.isNotEmpty) {
      sources[PaymentField.name] = const PaymentSource(PaymentSourceKind.correspondent);
    }
    String? remittance = reference;
    if (remittance != null) {
      sources[PaymentField.remittance] = sources[PaymentField.reference]!;
    } else if (doc.title.trim().isNotEmpty) {
      remittance = doc.title.trim();
      sources[PaymentField.remittance] = const PaymentSource(PaymentSourceKind.title);
    }
    return PaymentDraft(
      name: name == null || name.isEmpty ? null : name,
      iban: iban,
      bic: bic,
      amountCents: amount,
      reference: reference,
      remittance: remittance,
      ibanCandidates: candidates,
      sources: sources,
    );
  }

  /// Amount of a custom field: Paperless monetary strings (`EUR12.34`), plain numbers or text. Other currencies than
  /// EUR cannot be paid with a SEPA transfer and are ignored.
  static int? amountFromFieldValue(CustomField field, Object value) {
    if (value is num) return value.isFinite && value > 0 ? (value * 100).round() : null;
    final text = formatCustomFieldValue(field, value).trim();
    final currency = RegExp(r'^([A-Za-z]{3})').firstMatch(text)?[1];
    if (currency != null && currency.toUpperCase() != 'EUR') return null;
    return parseAmountCents(text);
  }

  // --- IBAN ---------------------------------------------------------------------------------------------------

  static final _ibanCandidate = RegExp(r'(?<![A-Za-z0-9])[A-Za-z]{2}\d{2}(?:[  ]?[A-Za-z0-9]){11,34}(?![A-Za-z0-9])');

  /// Valid IBANs in order of appearance, normalised, without duplicates.
  static List<String> findIbans(String text) {
    final found = <String>[];
    for (final match in _ibanCandidate.allMatches(text)) {
      var candidate = Iban.normalize(match[0]!);
      // Words glued behind the IBAN by OCR ("… 3201 BIC") are trimmed until the check digits match.
      while (candidate.length >= 15 && !Iban.isValid(candidate)) {
        candidate = candidate.substring(0, candidate.length - 1);
      }
      if (Iban.isValid(candidate) && !found.contains(candidate)) found.add(candidate);
    }
    return found;
  }

  // --- BIC ----------------------------------------------------------------------------------------------------

  static final _bic = RegExp(
    r'\b(?:BIC|SWIFT(?:[- ]?(?:Code|BIC))?)\b[^A-Za-z0-9\n]{0,8}([A-Za-z]{6}[A-Za-z0-9]{2}(?:[A-Za-z0-9]{3})?)\b',
    caseSensitive: false,
  );

  static String? findBic(String text) {
    for (final match in _bic.allMatches(text)) {
      final code = match[1]!;
      // A real code is printed in capitals; this keeps ordinary words ("BIC Angaben") out.
      if (code == code.toUpperCase() && Iban.isValidBic(code)) return code;
    }
    return null;
  }

  // --- amount -------------------------------------------------------------------------------------------------

  static const _numberPattern =
      r'(?<![\d.,])(?:\d{1,3}(?:[.,  \x27 ]?\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)(?![\d]|[.,]\d)';
  static final _number = RegExp(_numberPattern);
  static final _currencyNumber = RegExp(
    '(?:(?:€|EUR)\\s*$_numberPattern)|(?:$_numberPattern\\s*(?:€|EUR\\b))',
    caseSensitive: false,
  );
  static final _strongLabel = RegExp(
    r'(?<![A-Za-zäöüß])(?:gesamtbetrag|rechnungsbetrag|rechnungssumme|endbetrag|gesamtsumme|zahlbetrag|zu\s+zahlen(?:der\s+betrag)?|'
    r'zahlungsbetrag|offener\s+betrag|amount\s+due|total\s+due|balance\s+due|grand\s+total|total\s+amount)',
    caseSensitive: false,
  );
  static final _weakLabel = RegExp(
    r'(?<![A-Za-zäöüß])(?:summe|total|betrag|amount|gesamt)(?![A-Za-zäöüß])',
    caseSensitive: false,
  );
  static final _notATotal = RegExp(
    r'netto|net\b|mwst|ust\b|umsatzsteuer|vat|tax|steuer|zwischen|subtotal|rabatt|skonto|discount',
    caseSensitive: false,
  );

  /// Cents of the labelled total, else of the largest amount marked with € / EUR. Null when nothing was found.
  static int? findAmount(String text) {
    final lines = text.split(RegExp(r'\r?\n'));
    int? labelled(RegExp label, {required bool skipPartial}) {
      int? result;
      for (var i = 0; i < lines.length; i++) {
        if (skipPartial && _notATotal.hasMatch(lines[i])) continue;
        final match = label.firstMatch(lines[i]);
        if (match == null) continue;
        var value = _firstAmount(lines[i].substring(match.end));
        // Table layouts put the value on the next non-empty line.
        for (var j = i + 1; value == null && j < lines.length && j <= i + 2; j++) {
          if (lines[j].trim().isEmpty) continue;
          value = _firstAmount(lines[j]);
          break;
        }
        result = value ?? result;
      }
      return result;
    }

    final strong = labelled(_strongLabel, skipPartial: false);
    if (strong != null) return strong;
    final weak = labelled(_weakLabel, skipPartial: true);
    if (weak != null) return weak;
    int? largest;
    for (final match in _currencyNumber.allMatches(text)) {
      final cents = _firstAmount(match[0]!);
      if (cents != null && (largest == null || cents > largest)) largest = cents;
    }
    return largest;
  }

  static int? _firstAmount(String text) {
    for (final match in _number.allMatches(text)) {
      final cents = parseAmountCents(match[0]!);
      if (cents != null) return cents;
    }
    return null;
  }

  // --- reference ----------------------------------------------------------------------------------------------

  // In priority order. `free` labels take the rest of the line, the others a single token such as RE-2024-0042.
  static final _references = [
    (RegExp(r'zahlungsreferenz|payment\s+reference', caseSensitive: false), true),
    (RegExp(r'verwendungszweck', caseSensitive: false), true),
    (
      RegExp(
        r'rechnungs-?\s?(?:nummer|nr)\b\.?|rechnungsnr\.?|invoice\s+(?:no|number|nr|#)\b\.?|invoice\s*#',
        caseSensitive: false,
      ),
      false,
    ),
    (RegExp(r'kunden-?\s?(?:nummer|nr)\b\.?|customer\s+(?:no|number)\b\.?', caseSensitive: false), false),
  ];

  static String? findReference(String text) {
    for (final (label, free) in _references) {
      for (final match in label.allMatches(text)) {
        final rest = text.substring(match.end).split(RegExp(r'\r?\n')).first;
        final value = free
            ? rest.replaceFirst(RegExp(r'^[\s:.#\-–]+'), '').trim()
            : RegExp(r'^[\s:.#]*([A-Za-z0-9][A-Za-z0-9\-/._]{1,34})')
                  .firstMatch(rest)?[1]
                  ?.replaceFirst(RegExp(r'[.\-/_]+$'), '');
        if (value != null && value.length >= 2) return value.length > 140 ? value.substring(0, 140) : value;
      }
    }
    return null;
  }
}
