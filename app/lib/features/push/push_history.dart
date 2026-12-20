import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import 'push_payload.dart';
import 'push_server_client.dart';

/// Event history of one device with cursor pagination and read state.
class PushHistory extends ConsumerStatefulWidget {
  const PushHistory(
    this.api,
    this.deviceId,
    this.instanceId,
    this.accountId, {
    super.key,
  });
  final PushServerClient api;
  final String deviceId, instanceId, accountId;

  @override
  ConsumerState<PushHistory> createState() => _PushHistoryState();
}

class _PushHistoryState extends ConsumerState<PushHistory> {
  final items = <Json>[];
  String? cursor;
  Object? error;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load(reset: true);
  }

  Future<void> load({bool reset = false}) async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final page = await widget.api.listEvents(
        device: widget.deviceId,
        cursor: reset ? null : cursor,
      );
      if (!mounted) return;
      setState(() {
        if (reset) items.clear();
        items.addAll((page['items'] as List).cast<Json>());
        cursor = page['next_cursor'] as String?;
      });
    } catch (e) {
      if (mounted) error = e;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> markAll() async {
    try {
      await widget.api.markAllRead(device: widget.deviceId);
      await load(reset: true);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> open(Json item) async {
    final doc = item['doc'];
    final router = GoRouter.of(context);
    if (item['read'] != true) {
      try {
        await widget.api.markRead(item['id'], device: widget.deviceId);
        if (mounted) setState(() => item['read'] = true);
      } catch (_) {
        // Read state is cosmetic; opening the document must not depend on it.
      }
    }
    if (doc is int && item['instance'] == widget.instanceId) {
      router.go('/documents/$doc?account=${widget.accountId}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.pushHistory),
        actions: [
          IconButton(
            tooltip: l.pushMarkAllRead,
            icon: const Icon(Icons.done_all),
            onPressed: items.isEmpty ? null : markAll,
          ),
        ],
      ),
      body: Builder(
        builder: (context) {
          if (error != null && items.isEmpty) {
            return ErrorView(error: error!, onRetry: () => load(reset: true));
          }
          if (loading && items.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (items.isEmpty) {
            return EmptyState(icon: Icons.history, title: l.pushNoHistory);
          }
          return RefreshIndicator(
            onRefresh: () => load(reset: true),
            child: ListView(
              children: [
                for (final e in items)
                  ListTile(
                    leading: Icon(
                      e['read'] == true
                          ? Icons.notifications_none
                          : Icons.notifications_active_outlined,
                    ),
                    title: Text(
                      eventLabel(l, e['type'] as String?),
                      style: e['read'] == true
                          ? null
                          : const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${formatDate(context, DateTime.tryParse('${e['ts']}')?.toLocal())} · ${switch (e['status']) {
                        'sent' => l.pushSent,
                        'failed' => l.pushFailed,
                        _ => l.pushPending,
                      }}',
                    ),
                    onTap: () => open(e),
                  ),
                if (cursor != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextButton(
                      onPressed: loading ? null : () => load(),
                      child: Text(l.pushMore),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
