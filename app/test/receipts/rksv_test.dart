import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/receipts/rksv.dart';
import 'package:paperdeck/features/receipts/rksv_pdf.dart';

const _valid =
    '_R1-AT1_KASSE-1_1234_2024-03-15T14:30:45_12,34_0,00_5,00_0,00_0,00_dGVzdA==_1a2b3c_YWJjZA==_c2ln_bmF0-dXJl';

void main() {
  group('RksvReceipt.tryParse', () {
    test('parses the format of the official BMF/A-SIT demo receipts (standard Base64 signature)', () {
      const demo =
          '_R1-AT0_DEMO-CASH-BOX524_366585AD_2015-12-17T11:23:43_19,40_0,00_3,10_0,00_0,00_+N8e/LG2OMU=_'
          '-3667961875706356849_Hu1Ljm4RTCs=_XcLC1BMY6z2k1nkZIqrXdSdMvVCYKv9nZvjMMgvb/cxmZQRcahxKp+HrpGc/TFhD4ryCvGTzOhYo6Pwp8iRj+Q==';
      final r = RksvReceipt.tryParse(demo)!;
      expect(r.registerId, 'DEMO-CASH-BOX524');
      expect(r.receiptNumber, '366585AD');
      expect(r.totalCents, 2250);
    });

    test('parses a valid code', () {
      final r = RksvReceipt.tryParse(_valid)!;
      expect(r.suite, 'R1-AT1');
      expect(r.registerId, 'KASSE-1');
      expect(r.receiptNumber, '1234');
      expect(r.dateTime, DateTime(2024, 3, 15, 14, 30, 45));
      expect(r.amounts[RksvTaxRate.normal], 1234);
      expect(r.amounts[RksvTaxRate.reduced2], 500);
      expect(r.nonZero.map((e) => e.key.percent), [20, 13]);
      expect(r.totalCents, 1734);
      expect(r.raw, _valid);
    });

    test('keeps underscores of the base64url signature', () {
      expect(RksvReceipt.tryParse(_valid), isNotNull);
    });

    test('accepts negative amounts for returns', () {
      final r = RksvReceipt.tryParse(_valid.replaceFirst('12,34', '-12,34'))!;
      expect(r.amounts[RksvTaxRate.normal], -1234);
      expect(r.totalCents, -734);
    });

    test('rejects a wrong field count', () {
      final parts = _valid.split('_');
      expect(RksvReceipt.tryParse(parts.take(parts.length - 3).join('_')), isNull);
      expect(RksvReceipt.tryParse('_R1-AT1_A_1'), isNull);
    });

    test('rejects a wrong or impossible date', () {
      expect(RksvReceipt.tryParse(_valid.replaceFirst('2024-03-15T14:30:45', '15.03.2024 14:30')), isNull);
      expect(RksvReceipt.tryParse(_valid.replaceFirst('2024-03-15', '2024-02-30')), isNull);
      expect(RksvReceipt.tryParse(_valid.replaceFirst('14:30:45', '25:30:45')), isNull);
    });

    test('rejects bad suite, amount and missing leading underscore', () {
      expect(RksvReceipt.tryParse(_valid.replaceFirst('R1-AT1', 'XX')), isNull);
      expect(RksvReceipt.tryParse(_valid.replaceFirst('12,34', '12,345')), isNull);
      expect(RksvReceipt.tryParse(_valid.substring(1)), isNull);
    });
  });

  test('formats cents with German separators', () {
    expect(formatCents(1234), '12,34');
    expect(formatCents(5), '0,05');
    expect(formatCents(-500), '-5,00');
    expect(formatCents(123456789), '1.234.567,89');
    expect(RksvReceipt.parseAmount('7'), 700);
    expect(RksvReceipt.parseAmount('-0,5'), -50);
    expect(formatReceiptDate(DateTime(2024, 3, 5)), '05.03.2024');
  });

  group('ReceiptCode.classify', () {
    test('links, RKSV and unsupported', () {
      expect(ReceiptCode.classify(' https://shop.example.com/r/1 '), isA<ReceiptLink>());
      expect(ReceiptCode.classify(_valid), isA<ReceiptRksv>());
      expect(ReceiptCode.classify('ftp://example.com/x'), isA<ReceiptUnsupported>());
      final long = ReceiptCode.classify('x' * 200) as ReceiptUnsupported;
      expect(long.preview.length, 80);
    });
  });

  test('generates a PDF', () async {
    final bytes = await buildRksvPdf(RksvReceipt.tryParse(_valid)!);
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(500));
  });
}
