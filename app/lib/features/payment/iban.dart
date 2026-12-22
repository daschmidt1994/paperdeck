/// IBAN helpers (ISO 13616): normalisation, mod-97 check and display grouping.
class Iban {
  const Iban._();

  /// IBAN lengths of the SEPA countries. Other countries are only checked with mod-97.
  static const _lengths = {
    'AT': 20,
    'BE': 16,
    'BG': 22,
    'CH': 21,
    'CY': 28,
    'CZ': 24,
    'DE': 22,
    'DK': 18,
    'EE': 20,
    'ES': 24, //
    'FI': 18,
    'FR': 27,
    'GB': 22,
    'GR': 27,
    'HR': 21,
    'HU': 28,
    'IE': 22,
    'IS': 26,
    'IT': 27,
    'LI': 21, //
    'LT': 20,
    'LU': 20,
    'LV': 21,
    'MC': 27,
    'MT': 31,
    'NL': 18,
    'NO': 15,
    'PL': 28,
    'PT': 25,
    'RO': 24, //
    'SE': 24, 'SI': 19, 'SK': 24, 'SM': 27, 'VA': 22,
  };

  /// Upper case without spaces, dashes or other separators.
  static String normalize(String input) => input.replaceAll(RegExp(r'[\s \-.]'), '').toUpperCase();

  /// Groups of four characters separated by a space (`AT61 1904 …`).
  static String format(String input) {
    final iban = normalize(input);
    return [for (var i = 0; i < iban.length; i += 4) iban.substring(i, i + 4 > iban.length ? iban.length : i + 4)]
        .join(' ');
  }

  /// True for a well-formed IBAN with correct check digits. Spaces and lower case are accepted.
  static bool isValid(String input) {
    final iban = normalize(input);
    if (!RegExp(r'^[A-Z]{2}\d{2}[A-Z0-9]{11,30}$').hasMatch(iban)) return false;
    final length = _lengths[iban.substring(0, 2)];
    if (length != null && iban.length != length) return false;
    // Move the first four characters to the end, letters become 10..35, then reduce mod 97 digit by digit.
    var remainder = 0;
    for (final unit in (iban.substring(4) + iban.substring(0, 4)).codeUnits) {
      final value = unit >= 0x41 ? unit - 0x41 + 10 : unit - 0x30;
      remainder = (value > 9 ? remainder * 100 + value : remainder * 10 + value) % 97;
    }
    return remainder == 1;
  }

  static bool isValidBic(String input) =>
      RegExp(r'^[A-Z]{4}[A-Z]{2}[A-Z0-9]{2}(?:[A-Z0-9]{3})?$').hasMatch(input.replaceAll(' ', '').toUpperCase());
}
