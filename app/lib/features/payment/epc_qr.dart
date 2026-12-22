import 'dart:convert';

import 'amount.dart';
import 'iban.dart';

enum EpcProblem { name, iban, bic, amount, reference, remittance, referenceAndRemittance, tooLong }

class EpcException implements Exception {
  const EpcException(this.problem);
  final EpcProblem problem;
  @override
  String toString() => 'EpcException($problem)';
}

/// EPC069-12 v002 "GiroCode" payload (SEPA credit transfer, character set 1 = UTF-8, identification `SCT`).
class EpcPayload {
  const EpcPayload._();

  static const maxBytes = 331;
  static const maxName = 70;
  static const maxReference = 35;
  static const maxRemittance = 140;

  /// Builds the payload or throws an [EpcException] naming the first problem. Line breaks inside the text fields
  /// are collapsed to spaces. Exactly one of [reference] (structured) and [remittance] (free text) may be set.
  /// Trailing empty elements are omitted, which the specification allows.
  static String build({
    required String name,
    required String iban,
    String? bic,
    int? amountCents,
    String? reference,
    String? remittance,
  }) {
    String clean(String? s) => (s ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final beneficiary = clean(name);
    final structured = clean(reference);
    final text = clean(remittance);
    final bicCode = (bic ?? '').replaceAll(' ', '').toUpperCase();
    if (beneficiary.isEmpty || beneficiary.length > maxName) throw const EpcException(EpcProblem.name);
    if (!Iban.isValid(iban)) throw const EpcException(EpcProblem.iban);
    if (bicCode.isNotEmpty && !Iban.isValidBic(bicCode)) throw const EpcException(EpcProblem.bic);
    if (amountCents != null && (amountCents <= 0 || amountCents > maxAmountCents)) {
      throw const EpcException(EpcProblem.amount);
    }
    if (structured.length > maxReference) throw const EpcException(EpcProblem.reference);
    if (text.length > maxRemittance) throw const EpcException(EpcProblem.remittance);
    if (structured.isNotEmpty && text.isNotEmpty) throw const EpcException(EpcProblem.referenceAndRemittance);

    final lines = [
      'BCD',
      '002',
      '1',
      'SCT',
      bicCode,
      beneficiary,
      Iban.normalize(iban),
      amountCents == null ? '' : 'EUR${formatAmountCents(amountCents)}',
      '', // purpose code
      structured,
      text,
      '', // beneficiary to originator information
    ];
    while (lines.length > 7 && lines.last.isEmpty) {
      lines.removeLast();
    }
    final payload = lines.join('\n');
    if (utf8.encode(payload).length > maxBytes) throw const EpcException(EpcProblem.tooLong);
    return payload;
  }
}
