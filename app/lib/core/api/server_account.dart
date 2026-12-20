import 'dart:convert';

/// One configured Paperless-ngx instance. Non-secret fields live in this object (persisted as JSON in the
/// secure store index); secrets (token, header values, client certificate) are stored separately by
/// [AccountStore] in the platform keystore (iOS Keychain / Android Keystore-backed storage).
class ServerAccount {
  const ServerAccount({
    required this.id,
    required this.baseUrl,
    required this.username,
    this.displayName,
    this.apiVersion = 0,
    this.serverVersion,
    this.userId,
    this.headerNames = const [],
    this.pinnedCertSha256,
    this.hasCustomCa = false,
    this.hasClientCert = false,
    this.allowCleartext = false,
  });

  final String id;

  /// Normalised base URL without trailing slash and without `/api`, e.g. `https://paperless.example.com`.
  final String baseUrl;
  final String username;
  final String? displayName;

  /// Negotiated REST API version (0 = not yet negotiated).
  final int apiVersion;
  final String? serverVersion;
  final int? userId;

  /// Names of extra HTTP headers sent with every request (e.g. for Cloudflare Access / Authelia); values are secret.
  final List<String> headerNames;

  /// SHA-256 fingerprint (hex, lower-case) of a self-signed server certificate the user explicitly trusted.
  /// Only a certificate with exactly this fingerprint is accepted in addition to the normal trust chain.
  final String? pinnedCertSha256;
  final bool hasCustomCa;
  final bool hasClientCert;

  /// The user explicitly agreed to use plain HTTP (only sensible inside a trusted LAN/VPN).
  final bool allowCleartext;

  String get label => (displayName != null && displayName!.trim().isNotEmpty) ? displayName! : host;
  String get host => Uri.tryParse(baseUrl)?.host ?? baseUrl;
  bool get isHttps => baseUrl.startsWith('https://');

  ServerAccount copyWith({
    String? baseUrl,
    String? username,
    String? displayName,
    int? apiVersion,
    String? serverVersion,
    int? userId,
    List<String>? headerNames,
    String? pinnedCertSha256,
    bool clearPinnedCert = false,
    bool? hasCustomCa,
    bool? hasClientCert,
    bool? allowCleartext,
  }) => ServerAccount(
    id: id,
    baseUrl: baseUrl ?? this.baseUrl,
    username: username ?? this.username,
    displayName: displayName ?? this.displayName,
    apiVersion: apiVersion ?? this.apiVersion,
    serverVersion: serverVersion ?? this.serverVersion,
    userId: userId ?? this.userId,
    headerNames: headerNames ?? this.headerNames,
    pinnedCertSha256: clearPinnedCert ? null : (pinnedCertSha256 ?? this.pinnedCertSha256),
    hasCustomCa: hasCustomCa ?? this.hasCustomCa,
    hasClientCert: hasClientCert ?? this.hasClientCert,
    allowCleartext: allowCleartext ?? this.allowCleartext,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'base_url': baseUrl,
    'username': username,
    'display_name': displayName,
    'api_version': apiVersion,
    'server_version': serverVersion,
    'user_id': userId,
    'header_names': headerNames,
    'pinned_cert_sha256': pinnedCertSha256,
    'has_custom_ca': hasCustomCa,
    'has_client_cert': hasClientCert,
    'allow_cleartext': allowCleartext,
  };

  factory ServerAccount.fromJson(Map<String, dynamic> j) => ServerAccount(
    id: j['id'] as String,
    baseUrl: j['base_url'] as String,
    username: (j['username'] as String?) ?? '',
    displayName: j['display_name'] as String?,
    apiVersion: (j['api_version'] as int?) ?? 0,
    serverVersion: j['server_version'] as String?,
    userId: j['user_id'] as int?,
    headerNames: ((j['header_names'] as List?) ?? const []).cast<String>(),
    pinnedCertSha256: j['pinned_cert_sha256'] as String?,
    hasCustomCa: j['has_custom_ca'] == true,
    hasClientCert: j['has_client_cert'] == true,
    allowCleartext: j['allow_cleartext'] == true,
  );

  static List<ServerAccount> listFromJson(String raw) =>
      (jsonDecode(raw) as List).cast<Map<String, dynamic>>().map(ServerAccount.fromJson).toList();

  static String listToJson(List<ServerAccount> accounts) => jsonEncode(accounts.map((a) => a.toJson()).toList());
}

/// Secret material belonging to a [ServerAccount]. Never logged, never persisted outside the secure store.
class AccountSecrets {
  const AccountSecrets({
    required this.token,
    this.headers = const {},
    this.caPem,
    this.clientCertP12,
    this.clientCertPassword,
  });

  final String token;
  final Map<String, String> headers;
  final String? caPem;
  final List<int>? clientCertP12;
  final String? clientCertPassword;

  Map<String, dynamic> toJson() => {
    'token': token,
    'headers': headers,
    'ca_pem': caPem,
    'client_cert_p12': clientCertP12 == null ? null : base64Encode(clientCertP12!),
    'client_cert_password': clientCertPassword,
  };

  factory AccountSecrets.fromJson(Map<String, dynamic> j) => AccountSecrets(
    token: (j['token'] as String?) ?? '',
    headers: ((j['headers'] as Map?) ?? const {}).map((k, v) => MapEntry(k.toString(), v.toString())),
    caPem: j['ca_pem'] as String?,
    clientCertP12: j['client_cert_p12'] == null ? null : base64Decode(j['client_cert_p12'] as String),
    clientCertPassword: j['client_cert_password'] as String?,
  );

  AccountSecrets copyWith({String? token}) => AccountSecrets(
    token: token ?? this.token,
    headers: headers,
    caPem: caPem,
    clientCertP12: clientCertP12,
    clientCertPassword: clientCertPassword,
  );
}

/// Normalises user input like `paperless.local:8000/` or `https://x.example.com/api/` to a base URL.
/// Returns null when the input cannot be a URL. Scheme defaults to https.
String? normalizeBaseUrl(String input) {
  var s = input.trim();
  if (s.isEmpty) return null;
  if (!s.contains('://')) s = 'https://$s';
  final uri = Uri.tryParse(s);
  if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path.endsWith('/api')) path = path.substring(0, path.length - 4);
  return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: path).toString();
}
