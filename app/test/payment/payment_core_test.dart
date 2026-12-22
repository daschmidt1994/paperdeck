import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/features/payment/amount.dart';
import 'package:paperdeck/features/payment/epc_qr.dart';
import 'package:paperdeck/features/payment/iban.dart';
import 'package:paperdeck/features/payment/payment_extractor.dart';
import 'package:paperdeck/features/payment/payment_settings.dart';

const _at = 'AT61 1904 3002 3457 3201';
const _de = 'DE89 3704 0044 0532 0130 00';
const _own = 'AT02 2050 3021 0102 3600';

Document _doc({String title = 'Rechnung', String? content, List<CustomFieldValue> fields = const []}) =>
    Document(id: 1, title: title, content: content, customFields: fields);

void main() {
  group('IBAN', () {
    test('accepts valid IBANs with spaces, lower case and dashes', () {
      expect(Iban.isValid(_at), isTrue);
      expect(Iban.isValid(_de), isTrue);
      expect(Iban.isValid('at611904300234573201'), isTrue);
      expect(Iban.isValid(_own), isTrue);
    });
    test('rejects wrong check digits, wrong length and garbage', () {
      expect(Iban.isValid('AT62 1904 3002 3457 3201'), isFalse);
      expect(Iban.isValid('DE89 3704 0044 0532 0130 01'), isFalse);
      expect(Iban.isValid('AT61 1904 3002 3457 320'), isFalse);
      expect(Iban.isValid(''), isFalse);
      expect(Iban.isValid('hello world'), isFalse);
    });
    test('normalises and groups', () {
      expect(Iban.normalize('de89-3704 0044 0532 0130 00'), 'DE89370400440532013000');
      expect(Iban.format('AT611904300234573201'), _at);
    });
    test('BIC pattern', () {
      expect(Iban.isValidBic('GIBAATWWXXX'), isTrue);
      expect(Iban.isValidBic('gibaatww'), isTrue);
      expect(Iban.isValidBic('GIBAATW'), isFalse);
    });
  });

  group('amount', () {
    test('parses German and English formats', () {
      const expected = {
        '1.234,56': 123456,
        '1,234.56': 123456,
        '1234.56 €': 123456,
        '€ 12,00': 1200,
        'EUR 12.5': 1250,
        '12,5': 1250,
        '1.234': 123400,
        '1,234,567.89': 123456789,
        '0,99': 99,
        '1 234,56': 123456,
        '42': 4200,
      };
      expected.forEach((input, cents) => expect(parseAmountCents(input), cents, reason: input));
    });
    test('rejects negative, zero and malformed input', () {
      for (final input in ['-12,00', '0', '0,00', '', 'abc', '12,345,6', '1,2345', '12.03.2024']) {
        expect(parseAmountCents(input), isNull, reason: input);
      }
    });
    test('formats cents with a dot', () {
      expect(formatAmountCents(5), '0.05');
      expect(formatAmountCents(123456), '1234.56');
    });
  });

  group('EPC payload', () {
    test('exact payload for a known example', () {
      final payload = EpcPayload.build(
        name: 'Müller & Söhne GmbH',
        iban: _at,
        bic: 'GIBAATWWXXX',
        amountCents: 123456,
        remittance: 'Rechnung RE-2024-0042',
      );
      expect(
        payload,
        'BCD\n002\n1\nSCT\nGIBAATWWXXX\nMüller & Söhne GmbH\nAT611904300234573201\nEUR1234.56\n\n\nRechnung RE-2024-0042',
      );
    });
    test('structured reference lands on line 10, trailing empty lines are dropped', () {
      expect(
        EpcPayload.build(name: 'A', iban: _de, amountCents: 5, reference: 'RF18 5390 0754 7034'),
        'BCD\n002\n1\nSCT\n\nA\nDE89370400440532013000\nEUR0.05\n\nRF18 5390 0754 7034',
      );
    });
    test('amount, BIC and texts are optional', () {
      expect(EpcPayload.build(name: 'A', iban: _de), 'BCD\n002\n1\nSCT\n\nA\nDE89370400440532013000');
    });
    test('line breaks are collapsed', () {
      final p = EpcPayload.build(name: 'A\nB', iban: _de, remittance: 'x\r\ny');
      expect(p.split('\n')[5], 'A B');
      expect(p.endsWith('x y'), isTrue);
    });
    test('enforces limits', () {
      EpcProblem? problem(void Function() f) {
        try {
          f();
        } on EpcException catch (e) {
          return e.problem;
        }
        return null;
      }

      expect(problem(() => EpcPayload.build(name: 'A' * 71, iban: _de)), EpcProblem.name);
      expect(problem(() => EpcPayload.build(name: 'A' * 70, iban: _de)), isNull);
      expect(problem(() => EpcPayload.build(name: '', iban: _de)), EpcProblem.name);
      expect(problem(() => EpcPayload.build(name: 'A', iban: 'AT00')), EpcProblem.iban);
      expect(problem(() => EpcPayload.build(name: 'A', iban: _de, bic: 'XX')), EpcProblem.bic);
      expect(problem(() => EpcPayload.build(name: 'A', iban: _de, amountCents: 0)), EpcProblem.amount);
      expect(problem(() => EpcPayload.build(name: 'A', iban: _de, amountCents: maxAmountCents + 1)), EpcProblem.amount);
      expect(problem(() => EpcPayload.build(name: 'A', iban: _de, amountCents: maxAmountCents)), isNull);
      expect(problem(() => EpcPayload.build(name: 'A', iban: _de, reference: 'R' * 36)), EpcProblem.reference);
      expect(problem(() => EpcPayload.build(name: 'A', iban: _de, remittance: 'R' * 141)), EpcProblem.remittance);
      expect(
        problem(() => EpcPayload.build(name: 'A', iban: _de, reference: 'a', remittance: 'b')),
        EpcProblem.referenceAndRemittance,
      );
    });
    test('payload larger than 331 bytes is refused', () {
      final p = EpcPayload.build(name: 'Ä' * 70, iban: _de, remittance: 'x' * 100);
      expect(utf8.encode(p).length, lessThanOrEqualTo(331));
      expect(
        () => EpcPayload.build(name: 'Ä' * 70, iban: _de, bic: 'GIBAATWWXXX', amountCents: 1, remittance: 'ö' * 140),
        throwsA(isA<EpcException>().having((e) => e.problem, 'problem', EpcProblem.tooLong)),
      );
    });
  });

  group('extraction from OCR text', () {
    const settings = PaymentSettings(ownIbans: [_own]);
    PaymentDraft extract(String text, {PaymentSettings s = settings, String title = 'Rechnung 1'}) =>
        PaymentExtractor.extract(
          doc: _doc(title: title, content: text),
          fields: const {},
          settings: s,
          correspondent: 'Stadtwerke Beispiel GmbH',
        );

    test('German invoice: own IBAN ignored, labelled total wins over larger amounts', () {
      final draft = extract('''
Stadtwerke Beispiel GmbH
Rechnungsnummer: RE-2024-0042
Kundennummer: 99812
Pos 1 Strom 1.000,00 €
Nettobetrag 1.176,47 €
MwSt 19 % 223,53 €
Gesamtbetrag 1.400,00 €
Bitte überweisen Sie auf unser Konto:
IBAN: AT61 1904 3002 3457 3201
BIC: GIBAATWWXXX
Wir buchen nicht von Ihrem Konto $_own ab.
''');
      expect(draft.iban, 'AT611904300234573201');
      expect(draft.ibanCandidates, ['AT611904300234573201']);
      expect(draft.bic, 'GIBAATWWXXX');
      expect(draft.amountCents, 140000);
      expect(draft.reference, 'RE-2024-0042');
      expect(draft.remittance, 'RE-2024-0042');
      expect(draft.name, 'Stadtwerke Beispiel GmbH');
      expect(draft.sources[PaymentField.iban]!.kind, PaymentSourceKind.ocr);
      expect(draft.sources[PaymentField.name]!.kind, PaymentSourceKind.correspondent);
    });

    test('value on the next line, Verwendungszweck takes precedence', () {
      final draft = extract('''
Rechnung Nr. 2024-17 vom 12.03.2024
Zu zahlen
 123,45 EUR
Zahlung an DE89 3704 0044 0532 0130 00
Verwendungszweck: Rechnung 2024-17 Kunde 4711
''');
      expect(draft.amountCents, 12345);
      expect(draft.iban, 'DE89370400440532013000');
      expect(draft.reference, 'Rechnung 2024-17 Kunde 4711');
      expect(draft.bic, isNull);
    });

    test('English invoice with US number format', () {
      final draft = extract('''
Invoice no. INV-2291
Subtotal 2,000.00
VAT 380.00
Amount due: EUR 2,380.00
Pay to: de89 3704 0044 0532 0130 00 (SWIFT: COBADEFFXXX)
''', title: 'Acme invoice');
      expect(draft.amountCents, 238000);
      expect(draft.reference, 'INV-2291');
      expect(draft.bic, 'COBADEFFXXX');
      expect(draft.iban, 'DE89370400440532013000');
    });

    test('without labels the largest euro amount is used, dates are not amounts', () {
      final draft = extract('Datum 12.03.2024\nArtikel 12,00 €\nVersand 4,90 €\nAT61 1904 3002 3457 3201 BIC Test');
      expect(draft.amountCents, 1200);
      expect(draft.iban, 'AT611904300234573201');
    });

    test('several IBANs are all offered, duplicates collapse, own one is dropped', () {
      final draft = extract('$_own\n$_at\n$_de\n$_at');
      expect(draft.ibanCandidates, ['AT611904300234573201', 'DE89370400440532013000']);
      expect(draft.iban, 'AT611904300234573201');
    });

    test('invalid IBANs and plain text yield nothing; title becomes the remittance', () {
      final draft = extract('AT62 1904 3002 3457 3201\nvielen Dank', title: 'Brief');
      expect(draft.iban, isNull);
      expect(draft.amountCents, isNull);
      expect(draft.remittance, 'Brief');
      expect(draft.sources[PaymentField.remittance]!.kind, PaymentSourceKind.title);
    });
  });

  group('extraction from custom fields', () {
    const iban = CustomField(id: 1, name: 'IBAN', dataType: CustomFieldType.string);
    const amount = CustomField(id: 2, name: 'Betrag', dataType: CustomFieldType.monetary);
    const reference = CustomField(id: 3, name: 'Referenz', dataType: CustomFieldType.string);
    const settings = PaymentSettings(ibanField: 1, amountField: 2, referenceField: 3);
    final fields = {
      for (final f in [iban, amount, reference]) f.id: f,
    };

    test('mapped fields beat OCR', () {
      final draft = PaymentExtractor.extract(
        doc: _doc(
          content: 'Gesamtbetrag 5,00 €\nRechnungsnummer: OCR-1\n$_de',
          fields: const [
            CustomFieldValue(field: 1, value: _at),
            CustomFieldValue(field: 2, value: 'EUR12.34'),
            CustomFieldValue(field: 3, value: 'FELD-7'),
          ],
        ),
        fields: fields,
        settings: settings,
      );
      expect(draft.iban, 'AT611904300234573201');
      expect(draft.amountCents, 1234);
      expect(draft.reference, 'FELD-7');
      expect(draft.sources[PaymentField.amount]!.kind, PaymentSourceKind.customField);
      expect(draft.sources[PaymentField.amount]!.fieldName, 'Betrag');
      expect(draft.ibanCandidates, ['AT611904300234573201', 'DE89370400440532013000']);
    });

    test('a field that is empty or invalid falls through to OCR; foreign currency is ignored', () {
      final draft = PaymentExtractor.extract(
        doc: _doc(
          content: 'Gesamtbetrag 5,00 €',
          fields: const [
            CustomFieldValue(field: 1, value: 'kaputt'),
            CustomFieldValue(field: 2, value: 'USD12.00'),
          ],
        ),
        fields: fields,
        settings: settings,
      );
      expect(draft.iban, isNull);
      expect(draft.amountCents, 500);
      expect(draft.sources[PaymentField.amount]!.kind, PaymentSourceKind.ocr);
    });

    test('plain number fields', () {
      const float = CustomField(id: 2, name: 'Summe', dataType: CustomFieldType.float);
      expect(PaymentExtractor.amountFromFieldValue(float, 99.9), 9990);
      expect(PaymentExtractor.amountFromFieldValue(float, 0), isNull);
      expect(PaymentExtractor.amountFromFieldValue(amount, 'EUR1234.50'), 123450);
      expect(PaymentExtractor.amountFromFieldValue(amount, '12.30'), 1230);
    });
  });
}
