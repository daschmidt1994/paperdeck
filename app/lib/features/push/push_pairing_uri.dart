/// Parses `paperdeck://push-pair?url=<url>&token=<token>` deep-link URIs.

import 'package:url_launcher/url_launcher_string.dart';

final class PushPairingUri {
  final String url;
  final String token;

  const PushPairingUri({required this.url, required this.token});

  /// Try to parse a URI string. Returns null if not a matching scheme.
  static PushPairingUri? tryParse(String uriString) {
    if (!uriString.startsWith('paperdeck://push-pair')) return null;
    final parsed = Uri.parse(uriString);
    final url = parsed.queryParameters['url'];
    final token = parsed.queryParameters['token'];
    if (url == null || url.isEmpty || token == null || token.isEmpty) return null;
    // Validate URLs are http/https
    final urlUri = Uri.tryParse(url);
    if (urlUri == null || !['http', 'https'].contains(urlUri.scheme)) return null;
    return PushPairingUri(url: url, token: token);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is PushPairingUri && url == other.url && token == other.token;
  @override
  int get hashCode => Object.hash(url, token);
}
