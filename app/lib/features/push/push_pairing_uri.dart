/// A scanned code only fills the form. The user reviews the origin before pairing.
final class PushPairingUri {
  const PushPairingUri({required this.url, required this.token});
  final String url;
  final String token;

  static PushPairingUri? fromFields(String url, String token) {
    final base = Uri.tryParse(url.trim());
    if (base == null ||
        !{'https', 'http'}.contains(base.scheme) ||
        base.host.isEmpty ||
        base.authority.contains('@') ||
        base.hasQuery ||
        base.hasFragment ||
        RegExp(r'\s').hasMatch(url.trim()) ||
        !RegExp(r'^[!-~]+$').hasMatch(token.trim())) {
      return null;
    }
    return PushPairingUri(
      url: base.toString().replaceFirst(RegExp(r'/+$'), ''),
      token: token.trim(),
    );
  }

  static PushPairingUri? tryParse(String value) {
    try {
      final uri = Uri.tryParse(value);
      if (uri == null ||
          uri.scheme != 'paperdeck' ||
          uri.authority != 'push-pair' ||
          uri.path.isNotEmpty ||
          uri.hasFragment) {
        return null;
      }
      final args = uri.queryParametersAll;
      if (args['url']?.length != 1 || args['token']?.length != 1) return null;
      return fromFields(args['url']!.single, args['token']!.single);
    } on FormatException {
      return null;
    }
  }
}
