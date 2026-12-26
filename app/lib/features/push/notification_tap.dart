import 'push_payload.dart';
import 'push_server_client.dart';
import 'push_server_store.dart';

/// The events behind a tapped notification: several for a group summary, else the notification itself.
List<Json> tappedEvents(Json data) {
  if (data['type'] != 'group') return [data];
  final events = data['events'];
  return events is List ? [for (final e in events) if (e is Map) Json.from(e)] : [];
}

/// Where a tap leads. A summary of several events opens the history of the own push server, when there is one.
String? tapRoute(Json data, Map<String, String> accounts, Set<String> ownServerInstances) {
  final events = tappedEvents(data);
  if (data['type'] != 'group') return PushPayload(data).route(accounts);
  if (data['group'] == PushCategory.updates.name) return '/update';
  if (events.length == 1) return PushPayload(events.single).route(accounts);
  final own = events.any((e) {
    if (PushPayload(e).hosted) return false;
    final instance = e['instance'];
    return instance == null ? ownServerInstances.isNotEmpty : ownServerInstances.contains(instance);
  });
  return own ? '/notifications' : '/documents';
}

/// Marks the tapped events read on the own push server. Paperdeck Push keeps no history, so there is nothing to mark
/// for its events: removing the notification is all. Returns whether anything was marked.
Future<bool> markTappedRead(
  Json data,
  Iterable<PushServerConnection> connections,
  PushServerClient Function(PushServerConnection) client,
) async {
  var marked = false;
  for (final event in tappedEvents(data)) {
    final payload = PushPayload(event);
    final id = payload.id;
    // Update notifications created by the app itself are no server events.
    if (id == null || payload.hosted || id.startsWith('app_update:')) continue;
    final instance = event['instance'];
    // Hidden-privacy and server-wide events name no instance: event ids are unique, so ask every server.
    for (final c in connections.where((c) => instance == null || c.instanceId == instance)) {
      final api = client(c);
      try {
        await api.markRead(id, device: c.deviceId);
        marked = true;
      } catch (_) {
        // Offline or unknown event: it stays unread in the history.
      } finally {
        api.close();
      }
    }
  }
  return marked;
}
