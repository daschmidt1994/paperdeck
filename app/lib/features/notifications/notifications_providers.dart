import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/session.dart';
import '../../core/data/repository.dart';
import '../push/push_server_client.dart';
import '../push/push_server_store.dart';
import 'notification_event.dart';

/// Bumped whenever a push arrives while the app runs; the badge and the open centre refresh.
class PushArrivals extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final pushArrivalsProvider = NotifierProvider<PushArrivals, int>(PushArrivals.new);

/// Paired push connection of the active account, null when not (fully) paired.
final pushConnectionProvider = FutureProvider<PushServerConnection?>((ref) async {
  final account = ref.watch(activeAccountProvider);
  try {
    final c = await PushServerStore(ref.watch(secureKeyValueProvider)).load(account.id);
    return c?.deviceId == null || c?.instanceId == null ? null : c;
  } catch (_) {
    return null;
  }
});

Future<T> _withClient<T>(Ref ref, PushServerConnection c, Future<T> Function(PushServerClient api) body) async {
  final api = ref.read(pushClientFactoryProvider)(c);
  try {
    return await body(api);
  } finally {
    api.close();
  }
}

/// Unread events of this device as counted by the server (capped at [unreadCountLimit]).
const unreadCountLimit = 100;

///
/// A failed refresh surfaces as [AsyncError] that still carries the last known value, so the badge keeps it.
final unreadCountProvider = FutureProvider<int>(retry: (_, _) => null, (ref) async {
  ref.watch(pushArrivalsProvider);
  final c = await ref.watch(pushConnectionProvider.future);
  if (c == null) return 0;
  final page = await _withClient(
    ref,
    c,
    (api) => api.listEvents(device: c.deviceId, unread: true, limit: unreadCountLimit),
  );
  return PushEventPage.fromJson(page).items.length;
});

class NotificationsState {
  const NotificationsState({
    required this.items,
    this.cursor,
    this.fromCache = false,
    this.updatedAt,
    this.loadingMore = false,
    this.moreFailed = false,
  });

  final List<PushEvent> items;
  final String? cursor;
  final bool fromCache;
  final DateTime? updatedAt;
  final bool loadingMore, moreFailed;

  NotificationsState copyWith({List<PushEvent>? items, String? cursor, bool? loadingMore, bool? moreFailed}) =>
      NotificationsState(
        items: items ?? this.items,
        cursor: cursor ?? this.cursor,
        fromCache: fromCache,
        updatedAt: updatedAt,
        loadingMore: loadingMore ?? this.loadingMore,
        moreFailed: moreFailed ?? this.moreFailed,
      );
}

/// First page of the history (cached for offline use) plus cursor pagination and read state.
/// The argument selects the "unread only" filter.
class NotificationsController extends AsyncNotifier<NotificationsState> {
  NotificationsController(this.unreadOnly);
  final bool unreadOnly;

  @override
  Future<NotificationsState> build() async {
    ref.listen(pushArrivalsProvider, (_, _) => ref.invalidateSelf());
    final c = await ref.watch(pushConnectionProvider.future);
    if (c == null) return const NotificationsState(items: []);
    final result = await cachedFetch<PushEventPage>(
      ref,
      key: 'push.events.${c.deviceId}.${unreadOnly ? 'unread' : 'all'}',
      fetch: () async => PushEventPage.fromJson(
        await _withClient(ref, c, (api) => api.listEvents(device: c.deviceId, unread: unreadOnly)),
      ),
      encode: (p) => p.toJson(),
      decode: (v) => PushEventPage.fromJson(v! as Json),
    );
    return NotificationsState(
      items: result.data.items,
      cursor: result.data.nextCursor,
      fromCache: result.fromCache,
      updatedAt: result.updatedAt,
    );
  }

  Future<void> loadMore() async {
    final s = state.value;
    final c = ref.read(pushConnectionProvider).value;
    if (s == null || c == null || s.cursor == null || s.loadingMore || s.fromCache) return;
    state = AsyncData(s.copyWith(loadingMore: true, moreFailed: false));
    try {
      final page = PushEventPage.fromJson(
        await _withClient(ref, c, (api) => api.listEvents(device: c.deviceId, unread: unreadOnly, cursor: s.cursor)),
      );
      final known = {for (final e in s.items) e.id};
      state = AsyncData(
        NotificationsState(
          items: [...s.items, ...page.items.where((e) => !known.contains(e.id))],
          cursor: page.nextCursor,
          updatedAt: s.updatedAt,
        ),
      );
    } catch (_) {
      final now = state.value ?? s;
      state = AsyncData(now.copyWith(loadingMore: false, moreFailed: true));
    }
  }

  /// Marks one event read on the server, then reflects it locally. Throws on failure.
  Future<void> markRead(PushEvent event) async {
    final c = ref.read(pushConnectionProvider).value;
    if (c == null || event.read) return;
    await _withClient(ref, c, (api) => api.markRead(event.id, device: c.deviceId));
    final s = state.value;
    if (s != null) {
      state = AsyncData(s.copyWith(items: [for (final e in s.items) e.id == event.id ? e.asRead() : e]));
    }
    ref.invalidate(unreadCountProvider);
  }

  Future<void> markAllRead() async {
    final c = ref.read(pushConnectionProvider).value;
    if (c == null) return;
    await _withClient(ref, c, (api) => api.markAllRead(device: c.deviceId));
    ref.invalidate(unreadCountProvider);
    ref.invalidateSelf();
  }
}

final notificationsProvider = AsyncNotifierProvider.autoDispose
    .family<NotificationsController, NotificationsState, bool>(NotificationsController.new);

/// Paperless titles for the documents referenced by notifications ("1,5,9" → {1: "…"}). The push server never stores
/// titles, so they are looked up live; on errors (offline, no permission) the list falls back to the document number.
final notificationDocTitlesProvider = FutureProvider.autoDispose.family<Map<int, String>?, String>((ref, key) async {
  final ids = {for (final s in key.split(',')) ?int.tryParse(s)};
  try {
    return await ref.watch(clientProvider).documentTitles(ids);
  } catch (_) {
    // Unknown (offline, no permission): the list shows the document number only.
    return null;
  }
});
