/// Austrian cash register receipt code (RKSV, Registrierkassensicherheitsverordnung).
///
/// `_<suite>_<register>_<number>_<date>_<20%>_<10%>_<13%>_<0%>_<19%>_<counter>_<certificate>_<previous>_<signature>`
/// The signature is base64url and may itself contain `_`, so it takes the whole remainder.
/// The signature is NOT verified; the data is only displayed.
class RksvReceipt {
  const RksvReceipt({
    required this.raw,
    required this.suite,
    required this.registerId,
    required this.receiptNumber,
    required this.dateTime,
    required this.amounts,
  });

  final String raw;
  final String suite;
  final String registerId;
  final String receiptNumber;
  final DateTime dateTime;

  /// Gross amounts in cents, keyed by [RksvTaxRate] (negative for returns).
  final Map<RksvTaxRate, int> amounts;

  int get totalCents => amounts.values.fold(0, (sum, cents) => sum + cents);

  /// Rates with a non-zero amount, in code order.
  List<MapEntry<RksvTaxRate, int>> get nonZero => [
    for (final rate in RksvTaxRate.values)
      if ((amounts[rate] ?? 0) != 0) MapEntry(rate, amounts[rate]!),
  ];

  static const fieldCount = 13;
  static final _suite = RegExp(r'^R\d+-AT\d+$');
  static final _date = RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})$');
  static final _amount = RegExp(r'^(-?)(\d+)(?:[,.](\d{1,2}))?$');
  static final _base64 = RegExp(r'^[A-Za-z0-9+/]*={0,2}$');
  // The QR representation carries the signature as standard Base64; accept base64url as well.
  static final _base64Url = RegExp(r'^[A-Za-z0-9+/_\-]+={0,2}$');

  /// Returns null unless [raw] is a well-formed RKSV code.
  static RksvReceipt? tryParse(String raw) {
    final text = raw.trim();
    if (!text.startsWith('_')) return null;
    final fields = text.substring(1).split('_');
    if (fields.length < fieldCount) return null;
    // Everything after the 12th separator belongs to the base64url signature.
    final signature = fields.sublist(fieldCount - 1).join('_');
    final f = [...fields.take(fieldCount - 1), signature];
    if (!_suite.hasMatch(f[0]) || f[1].isEmpty || f[2].isEmpty) return null;
    final date = _parseDate(f[3]);
    if (date == null) return null;
    final amounts = <RksvTaxRate, int>{};
    for (final (i, rate) in RksvTaxRate.values.indexed) {
      final cents = parseAmount(f[4 + i]);
      if (cents == null) return null;
      amounts[rate] = cents;
    }
    // counter, certificate serial, previous signature (may be empty), signature
    if (!_base64.hasMatch(f[9]) || f[10].isEmpty || !_base64.hasMatch(f[11]) || !_base64Url.hasMatch(f[12])) {
      return null;
    }
    return RksvReceipt(raw: text, suite: f[0], registerId: f[1], receiptNumber: f[2], dateTime: date, amounts: amounts);
  }

  static DateTime? _parseDate(String s) {
    final m = _date.firstMatch(s);
    if (m == null) return null;
    final v = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
    final date = DateTime(v[0], v[1], v[2], v[3], v[4], v[5]);
    // DateTime rolls invalid values over (30 February); reject them.
    final same =
        date.year == v[0] &&
        date.month == v[1] &&
        date.day == v[2] &&
        date.hour == v[3] &&
        date.minute == v[4] &&
        date.second == v[5];
    return same ? date : null;
  }

  /// `12,34` / `-5,5` / `7` → cents. Empty counts as zero. Null when malformed.
  static int? parseAmount(String s) {
    final text = s.trim();
    if (text.isEmpty) return 0;
    final m = _amount.firstMatch(text);
    if (m == null) return null;
    final cents = int.parse(m[2]!) * 100 + int.parse((m[3] ?? '').padRight(2, '0'));
    return m[1] == '-' ? -cents : cents;
  }
}

enum RksvTaxRate {
  normal(20),
  reduced1(10),
  reduced2(13),
  zero(0),
  special(19);

  const RksvTaxRate(this.percent);
  final int percent;
}

/// German formatting of cents: `1.234,50`, `-5,00`.
String formatCents(int cents) {
  final abs = cents.abs();
  final whole = (abs ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return '${cents < 0 ? '-' : ''}$whole,${(abs % 100).toString().padLeft(2, '0')}';
}

String formatReceiptDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year.toString().padLeft(4, '0')}';

String formatReceiptTime(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')}';

/// What a scanned QR code turned out to be.
sealed class ReceiptCode {
  const ReceiptCode();

  static ReceiptCode classify(String raw) {
    final text = raw.trim();
    final uri = Uri.tryParse(text);
    if (uri != null && uri.hasAuthority && uri.host.isNotEmpty && (uri.scheme == 'http' || uri.scheme == 'https')) {
      return ReceiptLink(uri);
    }
    final rksv = RksvReceipt.tryParse(text);
    if (rksv != null) return ReceiptRksv(rksv);
    return ReceiptUnsupported(text.length <= 80 ? text : text.substring(0, 80));
  }
}

class ReceiptLink extends ReceiptCode {
  const ReceiptLink(this.uri);
  final Uri uri;
}

class ReceiptRksv extends ReceiptCode {
  const ReceiptRksv(this.receipt);
  final RksvReceipt receipt;
}

class ReceiptUnsupported extends ReceiptCode {
  const ReceiptUnsupported(this.preview);
  final String preview;
}
