/// Euro amounts are handled as integer cents so that binary floating point never alters a payment.
const maxAmountCents = 99999999999; // 999 999 999.99

/// Parses `1.234,56`, `1,234.56`, `1234.56`, `12,5`, `€ 12,00`, `12 EUR`. Null for anything that is not a positive amount.
int? parseAmountCents(String input) {
  var text = input.replaceAll(RegExp(r'EUR|€|[\s   \x27]', caseSensitive: false), '');
  if (text.startsWith('-') || text.startsWith('−') || text.startsWith('+')) {
    if (text.startsWith('+')) {
      text = text.substring(1);
    } else {
      return null;
    }
  }
  if (!RegExp(r'^\d[\d.,]*$').hasMatch(text)) return null;
  final lastDot = text.lastIndexOf('.');
  final lastComma = text.lastIndexOf(',');
  final last = lastDot > lastComma ? lastDot : lastComma;
  String whole = text;
  String fraction = '';
  if (last >= 0) {
    final after = text.length - last - 1;
    final separator = text[last];
    final repeated = text.indexOf(separator) != last;
    final mixed = lastDot >= 0 && lastComma >= 0;
    if (mixed || (!repeated && after != 3)) {
      // The last separator is the decimal one (1-2 digits); with a mixed pair the other one groups thousands.
      if (after < 1 || after > 2) return null;
      whole = text.substring(0, last);
      fraction = text.substring(last + 1);
    }
    // Otherwise every separator groups thousands ("1.234", "1,234,567").
  }
  if (!RegExp(r'^\d{1,3}(?:[.,]\d{3})+$|^\d+$').hasMatch(whole)) return null;
  final cents = int.tryParse(whole.replaceAll(RegExp(r'[.,]'), '') + fraction.padRight(2, '0'));
  return cents == null || cents <= 0 ? null : cents;
}

/// `1234` → `12.34` (dot notation as used in the EPC payload).
String formatAmountCents(int cents) => '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
