import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/widgets/common.dart';
import '../push/push_notifications.dart';
import '../push/push_payload.dart';
import 'notification_event.dart';
import 'notifications_providers.dart';

IconData categoryIcon(PushCategory c) => switch (c) {
  PushCategory.documents => Icons.description_outlined,
  PushCategory.errors => Icons.error_outline,
  PushCategory.reminders => Icons.event_outlined,
  PushCategory.server => Icons.dns_outlined,
  PushCategory.updates => Icons.system_update_outlined,
};

/// Icon of one event; reminder events get their own (the rest follow the category).
IconData eventIcon(String? type, PushCategory category) => switch (type) {
  'invoice_due' => Icons.receipt_long_outlined,
  'invoice_overdue' => Icons.assignment_late_outlined,
  'contract_expiring' => Icons.history_edu_outlined,
  'notice_period' => Icons.event_busy_outlined,
  'reminder' => Icons.notifications_active_outlined,
  'inbox_stale' => Icons.inbox_outlined,
  _ => categoryIcon(category),
};

/// Notification centre: the push server's delivery history of this device, grouped by day.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool unreadOnly = false;

  NotificationsController get controller => ref.read(notificationsProvider(unreadOnly).notifier);

  /// What the user sees in this list needs no system notification any more.
  void dismissShown(NotificationsState? s) {
    if (s != null) unawaited(ref.read(trayActionsProvider).dismissEvents([for (final e in s.items) e.id]));
  }

  Future<void> markAll() async {
    final instance = ref.read(pushConnectionProvider).value?.instanceId;
    try {
      await controller.markAllRead();
      // Also notifications of events beyond the loaded pages.
      await ref
          .read(trayActionsProvider)
          .dismissWhere((_, data) => !PushPayload(data).hosted && data['instance'] == instance);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> markRead(PushEvent e) async {
    try {
      await controller.markRead(e);
      await ref.read(trayActionsProvider).dismissEvents([e.id]);
    } catch (err) {
      if (mounted) showErrorSnack(context, err);
    }
  }

  Future<void> open(PushEvent e) async {
    final router = GoRouter.of(context);
    final c = ref.read(pushConnectionProvider).value;
    final account = ref.read(activeAccountProvider).id;
    unawaited(ref.read(trayActionsProvider).dismissEvents([e.id]));
    // Read state is cosmetic; opening the target must not depend on it.
    await controller.markRead(e).then((_) {}, onError: (_) {});
    final route = c?.instanceId == null ? null : e.route({c!.instanceId!: account});
    if (route != null) router.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final connection = ref.watch(pushConnectionProvider);
    final paired = connection.value != null;
    final state = paired ? ref.watch(notificationsProvider(unreadOnly)) : null;
    final hasUnread = state?.value?.items.any((e) => !e.read) ?? false;
    if (paired) {
      ref.listen(notificationsProvider(unreadOnly), (_, next) => dismissShown(next.value));
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(l.notifTitle),
        actions: [
          IconButton(
            tooltip: l.notifMarkAllRead,
            icon: const Icon(Icons.done_all),
            onPressed: hasUnread ? markAll : null,
          ),
        ],
      ),
      body: connection.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(error: e),
        data: (c) => c == null ? const _NotPaired() : _body(context, state!),
      ),
    );
  }

  Widget _body(BuildContext context, AsyncValue<NotificationsState> state) {
    final l = context.l10n;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              ChoiceChip(
                label: Text(l.notifAll),
                selected: !unreadOnly,
                onSelected: (_) => setState(() => unreadOnly = false),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: Text(l.notifUnread),
                selected: unreadOnly,
                onSelected: (_) => setState(() => unreadOnly = true),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncView<NotificationsState>(
            value: state,
            onRetry: () => ref.invalidate(notificationsProvider(unreadOnly)),
            data: (s) => Column(
              children: [
                if (s.fromCache) OfflineBanner(updatedAt: s.updatedAt),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      ref.invalidate(unreadCountProvider);
                      final _ = await ref.refresh(notificationsProvider(unreadOnly).future);
                    },
                    child: s.items.isEmpty ? _empty(context) : _list(context, s),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _empty(BuildContext context) => LayoutBuilder(
    builder: (context, box) => ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(
          height: box.maxHeight,
          child: EmptyState(
            icon: unreadOnly ? Icons.mark_email_read_outlined : Icons.notifications_none,
            title: unreadOnly ? context.l10n.notifEmptyUnread : context.l10n.notifEmpty,
          ),
        ),
      ],
    ),
  );

  Widget _list(BuildContext context, NotificationsState s) {
    final l = context.l10n;
    // Flatten to day headers, events and an optional pagination footer.
    final instance = ref.watch(pushConnectionProvider).value?.instanceId;
    final docIds = {
      for (final e in s.items)
        if (e.doc != null && e.instance == instance) e.doc!,
    }.toList()..sort();
    // null: titles unknown; a looked-up map without an id means the document is gone (trash or deleted).
    final titles = docIds.isEmpty ? null : ref.watch(notificationDocTitlesProvider(docIds.join(','))).value;
    final rows = <Object>[
      for (final g in groupByDay(s.items)) ...[g.day, ...g.events],
      if (s.cursor != null && !s.fromCache) s,
    ];
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final row = rows[i];
        if (row is DateTime) return _DayHeader(row);
        if (row is PushEvent) {
          final tile = _EventTile(
            row,
            title: row.instance == instance ? (titles?[row.doc]) : null,
            gone: row.instance == instance && row.doc != null && titles != null && !titles.containsKey(row.doc),
            onTap: () => open(row),
          );
          if (row.read) return KeyedSubtree(key: ValueKey(row.id), child: tile);
          return Dismissible(
            key: ValueKey(row.id),
            direction: DismissDirection.horizontal,
            background: _swipeBackground(context, Alignment.centerLeft, l.notifMarkRead),
            secondaryBackground: _swipeBackground(context, Alignment.centerRight, l.notifMarkRead),
            // Mark read on the server, then let the row spring back (it stays in the list).
            confirmDismiss: (_) async {
              await markRead(row);
              return false;
            },
            child: tile,
          );
        }
        return _Footer(s, onMore: controller.loadMore);
      },
    );
  }

  Widget _swipeBackground(BuildContext context, Alignment alignment, String label) => Container(
    color: context.colors.primaryContainer,
    alignment: alignment,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.done, color: context.colors.onPrimaryContainer),
        const SizedBox(width: 8),
        Text(label, style: TextStyle(color: context.colors.onPrimaryContainer)),
      ],
    ),
  );
}

class _DayHeader extends StatelessWidget {
  const _DayHeader(this.day);
  final DateTime day;

  String label(BuildContext context) {
    final l = context.l10n;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (day == today) return l.notifToday;
    if (day == DateTime(today.year, today.month, today.day - 1)) return l.notifYesterday;
    return DateFormat.yMMMEd(Localizations.localeOf(context).toString()).format(day);
  }

  @override
  Widget build(BuildContext context) => SectionHeader(label(context));
}

class _EventTile extends StatelessWidget {
  const _EventTile(this.event, {required this.onTap, this.title, this.gone = false});

  /// The referenced document no longer exists in Paperless (trash or deleted).
  final bool gone;
  final PushEvent event;

  /// Paperless title of the referenced document, when it could be looked up.
  final String? title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final failed = event.category == PushCategory.errors;
    final unread = !event.read;
    final details = [
      if (title != null)
        title!
      else if (event.doc != null)
        gone ? l.notifDocumentGone('${event.doc}') : l.notifDocument('${event.doc}'),
      if (event.status == 'failed') l.notifDeliveryFailed,
    ].join(' · ');
    final time = DateFormat.Hm(Localizations.localeOf(context).toString()).format(event.ts.toLocal());
    return ListTile(
      leading: Icon(eventIcon(event.type, event.category), color: failed ? context.colors.error : null),
      title: Text(eventLabel(l, event.type), style: unread ? const TextStyle(fontWeight: FontWeight.w700) : null),
      subtitle: details.isEmpty ? null : Text(details),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(time, style: context.text.labelMedium),
          if (unread) ...[
            const SizedBox(width: 8),
            Container(
              key: const ValueKey('unread-dot'),
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: context.colors.primary, shape: BoxShape.circle),
            ),
          ],
        ],
      ),
      onTap: onTap,
    );
  }
}

/// Spinner (or retry button) at the end of the list; building it requests the next page.
class _Footer extends StatefulWidget {
  const _Footer(this.state, {required this.onMore});
  final NotificationsState state;
  final Future<void> Function() onMore;

  @override
  State<_Footer> createState() => _FooterState();
}

class _FooterState extends State<_Footer> {
  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.state.moreFailed) widget.onMore();
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Center(
      child: widget.state.moreFailed
          ? TextButton.icon(
              onPressed: widget.onMore,
              icon: const Icon(Icons.refresh),
              label: Text(context.l10n.notifLoadMoreFailed),
            )
          : const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
    ),
  );
}

class _NotPaired extends StatelessWidget {
  const _NotPaired();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return EmptyState(
      icon: Icons.notifications_off_outlined,
      title: l.notifNotPaired,
      message: l.notifNotPairedHint,
      action: FilledButton.icon(
        onPressed: () => context.push(Routes.settings),
        icon: const Icon(Icons.settings_outlined),
        label: Text(l.notifOpenPushSettings),
      ),
    );
  }
}
