import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

/// TLS settings for one server. Certificate verification is never disabled globally: a self-signed certificate
/// is only accepted when its SHA-256 fingerprint equals the one the user explicitly confirmed.
class TlsOptions {
  const TlsOptions({this.caPem, this.clientCertP12, this.clientCertPassword, this.pinnedSha256});

  final String? caPem;
  final List<int>? clientCertP12;
  final String? clientCertPassword;
  final String? pinnedSha256;
}

/// Records the fingerprint of the last certificate the TLS layer rejected, so the UI can offer to trust it.
class CertificateProbe {
  String? lastRejectedSha256;
}

String certificateSha256(X509Certificate cert) => sha256.convert(cert.der).toString();

/// Formats a hex fingerprint as `AB:CD:…` for display.
String formatFingerprint(String hex) {
  final up = hex.toUpperCase();
  final parts = <String>[];
  for (var i = 0; i + 2 <= up.length; i += 2) {
    parts.add(up.substring(i, i + 2));
  }
  return parts.join(':');
}

Dio createDio({
  required String baseUrl,
  TlsOptions tls = const TlsOptions(),
  CertificateProbe? probe,
  Duration connectTimeout = const Duration(seconds: 15),
  Duration receiveTimeout = const Duration(seconds: 60),
}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
      sendTimeout: const Duration(minutes: 10),
      followRedirects: true,
      maxRedirects: 5,
      responseType: ResponseType.json,
    ),
  );
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final context = SecurityContext(withTrustedRoots: true);
      if (tls.caPem != null && tls.caPem!.trim().isNotEmpty) {
        context.setTrustedCertificatesBytes(utf8.encode(tls.caPem!));
      }
      if (tls.clientCertP12 != null) {
        context.useCertificateChainBytes(tls.clientCertP12!, password: tls.clientCertPassword);
        context.usePrivateKeyBytes(tls.clientCertP12!, password: tls.clientCertPassword);
      }
      final client = HttpClient(context: context)
        ..idleTimeout = const Duration(seconds: 30)
        ..userAgent = 'Paperdeck';
      client.badCertificateCallback = (cert, host, port) {
        final fp = certificateSha256(cert);
        probe?.lastRejectedSha256 = fp;
        return tls.pinnedSha256 != null && tls.pinnedSha256 == fp;
      };
      return client;
    },
  );
  return dio;
}
