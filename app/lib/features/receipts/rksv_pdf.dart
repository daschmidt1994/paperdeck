import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'rksv.dart';

/// One A6 page for an RKSV receipt. The PDF uses the built-in Helvetica/Courier fonts (Latin-1 only),
/// so the currency is written as "EUR".
Future<Uint8List> buildRksvPdf(RksvReceipt receipt) async {
  final doc = pw.Document(title: 'Kassenbon (RKSV)', creator: 'Paperdeck');
  pw.TextStyle style(double size, {bool bold = false}) =>
      pw.TextStyle(font: bold ? pw.Font.helveticaBold() : pw.Font.helvetica(), fontSize: size);
  pw.Widget row(String label, String value, {bool bold = false}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(label, style: style(9, bold: bold)),
        pw.Text(value, style: style(9, bold: bold)),
      ],
    ),
  );

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a6,
      margin: const pw.EdgeInsets.all(20),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Text('Kassenbon (RKSV)', style: style(15, bold: true)),
          pw.SizedBox(height: 8),
          row('Datum', formatReceiptDate(receipt.dateTime)),
          row('Uhrzeit', formatReceiptTime(receipt.dateTime)),
          row('Kassen-ID', receipt.registerId),
          row('Belegnummer', receipt.receiptNumber),
          pw.SizedBox(height: 8),
          pw.Divider(thickness: .5),
          row('Steuersatz', 'Brutto EUR', bold: true),
          for (final entry in receipt.nonZero) row('${entry.key.percent} %', formatCents(entry.value)),
          pw.Divider(thickness: .5),
          row('Summe', formatCents(receipt.totalCents), bold: true),
          pw.SizedBox(height: 10),
          pw.Center(
            child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: receipt.raw, width: 90, height: 90),
          ),
          pw.SizedBox(height: 6),
          pw.Text(receipt.raw, style: pw.TextStyle(font: pw.Font.courier(), fontSize: 4.5)),
          pw.Spacer(),
          pw.Text(
            'Erzeugt von Paperdeck aus dem RKSV-QR-Code; Händlername ist im Code nicht enthalten. '
            'Signatur nicht geprüft.',
            style: style(6.5),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}
