import '../push/push_payload.dart';
import '../push/push_server_client.dart';

/// One delivery-history entry of the push server (`EventItem`).
class PushEvent {
  const PushEvent({
    required this.id,
    required this.type,
    required this.ts,
    required this.status,
    required this.read,
    this.instance,
    this.doc,
  });

  factory PushEvent.fromJson(Json j) => PushEvent(
    id: j['id'] as String,
    type: j['type'] as String? ?? '',
    ts: DateTime.parse(j['ts'] as String),
    status: j['status'] as String? ?? '',
    read: j['read'] == true,
    instance: j['instance'] as String?,
    doc: j['doc'] as int?,
  );

  final String id, type, status;
  final DateTime ts;
  final bool read;
  final String? instance;
  final int? doc;

  Json toJson() => {
    'id': id,
    'type': type,
    'ts': ts.toIso8601String(),
    'status': status,
    'read': read,
    'instance': instance,
    'doc': doc,
  };

  PushEvent asRead() =>
      PushEvent(id: id, type: type, ts: ts, status: status, read: true, instance: instance, doc: doc);

  PushCategory get category => PushPayload({'type': type}).category;

  /// Deep link of the target document, or null when it belongs to another account.
  String? route(Map<String, String> accounts) => PushPayload(toJson()).route(accounts);
}

/// A page of events as returned by `GET /events`.
class PushEventPage {
  const PushEventPage(this.items, this.nextCursor);

  factory PushEventPage.fromJson(Json j) => PushEventPage([
    for (final e in (j['items'] as List).cast<Json>()) PushEvent.fromJson(e),
  ], j['next_cursor'] as String?);

  final List<PushEvent> items;
  final String? nextCursor;

  Json toJson() => {'items': items.map((e) => e.toJson()).toList(), 'next_cursor': nextCursor};
}

class EventDayGroup {
  const EventDayGroup(this.day, this.events);
  final DateTime day;
  final List<PushEvent> events;
}

/// Groups newest-first events by local calendar day.
List<EventDayGroup> groupByDay(Iterable<PushEvent> events) {
  final groups = <EventDayGroup>[];
  for (final e in events) {
    final local = e.ts.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    if (groups.isEmpty || groups.last.day != day) groups.add(EventDayGroup(day, []));
    groups.last.events.add(e);
  }
  return groups;
}
