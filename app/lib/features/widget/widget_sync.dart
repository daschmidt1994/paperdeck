import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/server_account.dart';
import '../../core/data/repository.dart';
import '../../core/storage/app_settings.dart';
import '../inbox/inbox_providers.dart';
import '../notifications/notifications_providers.dart';
import 'widget_bridge.dart';
import 'widget_snapshot.dart';

/// Short label of the account shown in the widget header: the display name, else the host (never credentials).
String widgetAccountLabel(ServerAccount account) {
  final name = account.displayName?.trim();
  if (name != null && name.isNotEmpty) return name;
  final host = Uri.tryParse(account.baseUrl)?.host ?? '';
  return host.isNotEmpty ? host : account.username;
}

/// Latest inbox documents for the widget, reloaded together with the statistics. Titles are only fetched when the
/// user allows them; a failure only means "no titles", the counts still update.
final widgetInboxProvider = FutureProvider<List<WidgetDocument>>((ref) async {
  if (!ref.watch(appSettingsProvider.select((s) => s.widgetShowTitles))) return const [];
  await ref.watch(statisticsProvider.future);
  final client = ref.watch(clientProvider);
  try {
    final cached = await cachedFetch<List<WidgetDocument>>(
      ref,
      key: 'widget.inbox',
      fetch: () async {
        final page = await client.documents(inboxQuery, pageSize: widgetMaxDocuments, summaryOnly: true);
        return [for (final d in page.results) WidgetDocument(d.id, d.title)];
      },
      encode: (docs) => [
        for (final d in docs) {'id': d.id, 'title': d.title},
      ],
      decode: (json) => [
        for (final d in json! as List<dynamic>)
          WidgetDocument((d as Map<String, dynamic>)['id'] as int, d['title'] as String),
      ],
    );
    return cached.data;
  } on ApiException {
    return const [];
  }
});

/// The snapshot for the active account; null while the stored session, the statistics or the titles are loading
/// (or failed): the widget then keeps what it last showed.
final widgetSnapshotProvider = Provider<WidgetSnapshot?>((ref) {
  final session = ref.watch(sessionProvider);
  if (!session.hasValue) return null;
  final active = session.requireValue.active;
  final language = ref.watch(appSettingsProvider.select((s) => s.localeCode)) ?? '';
  if (active == null || !session.requireValue.isLoggedIn) return WidgetSnapshot.signedOut(language: language);
  final showTitles = ref.watch(appSettingsProvider.select((s) => s.widgetShowTitles));
  final stats = ref.watch(statisticsProvider);
  final titles = showTitles ? ref.watch(widgetInboxProvider) : const AsyncData(<WidgetDocument>[]);
  if (stats.isLoading || titles.isLoading) return null;
  final loaded = stats.value;
  if (loaded == null) return null;
  return WidgetSnapshot.signedIn(
    accountId: active.id,
    accountLabel: widgetAccountLabel(active),
    inbox: loaded.data.documentsInbox ?? 0,
    total: loaded.data.documentsTotal,
    updatedAt: loaded.updatedAt ?? DateTime.now(),
    showTitles: showTitles,
    titles: titles.value ?? const [],
    language: language,
  );
});

/// Publishes a new snapshot whenever statistics, the inbox, the account, the login state or the title setting change.
/// Statistics load on the dashboard/shell, after uploads, on sync and after a foreground push (invalidated here).
final widgetSyncProvider = Provider<void>((ref) {
  final bridge = ref.watch(widgetBridgeProvider);
  if (!bridge.supported) return;
  ref.listen(pushArrivalsProvider, (_, _) {
    if (ref.read(sessionProvider).value?.isLoggedIn ?? false) ref.invalidate(statisticsProvider);
  });
  WidgetSnapshot? last;
  ref.listen(widgetSnapshotProvider, (_, next) {
    final snapshot = next;
    if (snapshot == null || snapshot == last) return;
    last = snapshot;
    // No widget placed or plugin unavailable: nothing to update.
    unawaited(bridge.publish(snapshot).catchError((Object _) {}));
  }, fireImmediately: true);
});
