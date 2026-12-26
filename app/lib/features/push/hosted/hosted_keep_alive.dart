import 'hosted_push_client.dart';
import 'hosted_store.dart';

/// The relay deletes installations without an authenticated call for 90 days, also those that only receive pushes
/// (`docs/dev/hosted-push-api.md` § Retention). Called on app start ([force]), and at most daily on resume and when
/// a push arrives in the background.
Future<void> hostedKeepAlive(
  HostedStore store,
  HostedPushClient Function(HostedCredentials) client, {
  required DateTime now,
  bool force = false,
}) async {
  final installation = await store.installation();
  if (installation == null) return;
  if (!force) {
    final last = await store.lastSeen();
    if (last != null && now.difference(last).abs() < const Duration(days: 1)) return;
  }
  final api = client(installation.credentials);
  try {
    await api.me();
    await store.saveLastSeen(now);
  } finally {
    api.close();
  }
}
