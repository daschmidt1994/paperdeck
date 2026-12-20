import '../api/api_exception.dart';

/// Global Riverpod retry policy: only transient failures (network, 5xx) are retried, with exponential backoff
/// (1 s, 2 s, 4 s). Permission, validation and not-found errors surface immediately instead of hammering the
/// server – Riverpod's default would retry every error.
Duration? paperdeckRetry(int retryCount, Object error) {
  if (retryCount >= 3) return null;
  final transient = error is ApiException &&
      (error.kind == ApiErrorKind.network || error.kind == ApiErrorKind.server);
  if (!transient) return null;
  return Duration(seconds: 1 << retryCount);
}
