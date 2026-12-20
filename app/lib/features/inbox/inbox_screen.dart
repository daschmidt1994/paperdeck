import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/document_card.dart';
import '../documents/quick_edit_sheet.dart';
import 'inbox_providers.dart';

class InboxScreen extends ConsumerWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Inbox(key: ObjectKey(ref.watch(clientProvider)));
}

class _Inbox extends ConsumerStatefulWidget {
  const _Inbox({super.key});

  @override
  ConsumerState<_Inbox> createState() => _InboxState();
}

class _InboxState extends ConsumerState<_Inbox> {
  final _extra = <Document>[];
  int _page = 1;
  bool _hasNext = false;
  bool _loadingMore = false;
  bool _saving = false;
  final _dismissed = <int>{};

  Future<void> _refresh() async {
    ref.invalidate(statisticsProvider);
    ref.invalidate(inboxProvider);
    try {
      final stats = await ref.read(statisticsProvider.future);
      if (mounted && stats.data.inboxTags.isNotEmpty) {
        await ref.read(inboxProvider.future);
      }
    } catch (_) {
      // The watched providers display errors with a retry action.
    }
  }

  Future<void> _loadMore(Paginated<Document> first) async {
    setState(() => _loadingMore = true);
    try {
      final next = await ref.read(clientProvider).documents(inboxQuery, page: _page + 1);
      if (!mounted || ref.read(inboxProvider).value?.data != first) return;
      final seen = {
        for (final doc in [...first.results, ..._extra]) doc.id,
      };
      _extra.addAll(next.results.where((d) => seen.add(d.id)));
      _hasNext = next.hasMore && next.results.isNotEmpty;
      _page++;
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<bool> _write(Future<TaskStatus> Function() operation) async {
    if (_saving) return false;
    setState(() => _saving = true);
    try {
      final status = await operation();
      if (!mounted) return false;
      if (status == TaskStatus.success) return true;
      showSnack(context, status == TaskStatus.pending ? context.l10n.inboxQueued : context.l10n.inboxFailed);
      await _refresh();
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    return false;
  }

  void _changed({bool deleted = false}) {
    if (deleted) {
      invalidateMetadata(ref.invalidate);
    } else {
      ref.invalidate(labelsProvider(LabelKind.tag));
    }
    _refresh();
  }

  Future<void> _markAll(Paginated<Document> first, List<int> tags) async {
    final l = context.l10n;
    final confirmed = await confirmDialog(
      context,
      title: l.inboxMarkAllDone,
      message: l.inboxMarkAllDoneConfirm(first.count),
      confirmLabel: l.inboxMarkAllDone,
    );
    if (!confirmed || !mounted) return;
    final ids = first.all.length == first.count ? first.all : null;
    final ok = await _write(() => editInboxTags(ref.read(clientProvider), ids, tags));
    if (mounted && ok) _changed();
  }

  Widget _card(Document doc, List<int> tags, bool offline) {
    final card = DocumentCard(
      document: doc,
      onTap: () async {
        await context.push(Routes.document(doc.id));
        if (mounted) await _refresh();
      },
      onQuickEdit: offline || !doc.userCanChange
          ? null
          : () async {
              final updated = await showQuickEdit(context, doc);
              if (updated != null && mounted) _changed();
            },
    );
    if (offline || !doc.userCanChange) return card;
    final removed = doc.tags.where(tags.contains).toSet().toList();
    final l = context.l10n;
    final client = ref.read(clientProvider);
    return Dismissible(
      key: ValueKey(doc.id),
      direction: removed.isEmpty ? DismissDirection.endToStart : DismissDirection.horizontal,
      background: _background(false),
      secondaryBackground: _background(true),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          return _write(() => editInboxTags(client, [doc.id], removed));
        }
        final confirmed = await confirmDialog(
          context,
          title: l.actionDelete,
          message: l.inboxDeleteConfirm(doc.title),
          confirmLabel: l.actionDelete,
          destructive: true,
        );
        if (!confirmed || !mounted) return false;
        return _write(() async {
          await client.deleteDocument(doc.id);
          return TaskStatus.success;
        });
      },
      onDismissed: (direction) {
        setState(() => _dismissed.add(doc.id));
        final deleted = direction == DismissDirection.endToStart;
        _changed(deleted: deleted);
        if (!deleted) {
          showSnack(
            context,
            l.inboxDone,
            action: SnackBarAction(
              label: l.actionUndo,
              onPressed: () async {
                if (!mounted) return;
                final ok = await _write(() => editInboxTags(client, [doc.id], removed, undo: true));
                if (mounted && ok) _changed();
              },
            ),
          );
        }
      },
      child: card,
    );
  }

  Widget _background(bool delete) => Container(
    alignment: delete ? Alignment.centerRight : Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      color: delete ? context.colors.errorContainer : context.colors.primaryContainer,
    ),
    child: Icon(
      delete ? Icons.delete_outline : Icons.done,
      semanticLabel: delete ? context.l10n.actionDelete : context.l10n.inboxMarkDone,
      color: delete ? context.colors.onErrorContainer : context.colors.onPrimaryContainer,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(statisticsProvider);
    final l = context.l10n;
    final metadata = stats.asData?.value;
    final hasInbox = metadata?.data.inboxTags.isNotEmpty == true;
    if (hasInbox) {
      ref.listen(inboxProvider, (_, next) {
        // Refreshing AsyncData still contains the dismissed rows.
        if (next is AsyncData && !next.isLoading) {
          _extra.clear();
          _page = 1;
          _dismissed.clear();
        }
      });
    }
    final first = hasInbox ? ref.watch(inboxProvider) : null;
    final page = first?.asData?.value;
    final offline = page?.fromCache == true || metadata?.fromCache == true;
    final error = stats.error ?? first?.error;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: _saving || stats.isRefreshing || first?.isRefreshing == true
                ? const LinearProgressIndicator()
                : null,
          ),
          if (offline)
            SliverToBoxAdapter(
              child: OfflineBanner(updatedAt: page?.fromCache == true ? page?.updatedAt : metadata?.updatedAt),
            ),
          if (error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: ErrorView(error: error, onRetry: _refresh),
            )
          else if (metadata != null && !hasInbox)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(icon: Icons.inbox_outlined, title: l.inboxNoTagTitle, message: l.inboxNoTagMessage),
            )
          else if (page == null || metadata == null)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
          else
            ..._documents(page.data, metadata.data.inboxTags, offline),
        ],
      ),
    );
  }

  List<Widget> _documents(Paginated<Document> first, List<int> tags, bool offline) {
    final docs = [...first.results, ..._extra]..removeWhere((d) => _dismissed.contains(d.id));
    final l = context.l10n;
    if (docs.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(Icons.folder_outlined, size: 96, color: context.colors.onSurfaceVariant),
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Icon(Icons.check, size: 34, color: context.colors.primary),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text(l.inboxEmptyTitle, style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(32, 12, 32, 0),
                  child: Text(
                    l.inboxEmptyMessage,
                    textAlign: TextAlign.center,
                    style: context.text.bodyLarge?.copyWith(color: context.colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.inbox_outlined, color: context.colors.primary),
                  const SizedBox(width: 8),
                  Text(l.navInbox, style: context.text.titleMedium),
                  const SizedBox(width: 8),
                  CountBadge(first.count - _dismissed.length),
                ],
              ),
              TextButton.icon(
                onPressed: offline || _saving || _dismissed.isNotEmpty ? null : () => _markAll(first, tags),
                icon: const Icon(Icons.done_all),
                label: Text(l.inboxMarkAllDone),
              ),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverList.separated(
          itemCount: docs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, index) => _card(docs[index], tags, offline),
        ),
      ),
      if (!offline && (_page == 1 ? first.hasMore : _hasNext))
        SliverToBoxAdapter(
          child: Center(
            child: _loadingMore
                ? const CircularProgressIndicator()
                : TextButton(onPressed: () => _loadMore(first), child: Text(l.inboxLoadMore)),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 16)),
    ];
  }
}
