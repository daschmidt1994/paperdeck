import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import '../../l10n/gen/app_localizations.dart';
import 'inbox_providers.dart';

/// Inbox tab (tab 4): documents with inbox tag, swipe right = mark done, swipe left = delete.
class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  int _page = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    invalidateMetadata(ref.invalidate);
    await Future.delayed(const Duration(milliseconds: 50));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final stats = ref.watch(statisticsProvider);
    final hasTag = ref.watch(hasInboxTagProvider);
    final inboxDocs = ref.watch(inboxProvider(_page));
    final total = ref.watch(inboxTotalProvider);

    final documents = switch (inboxDocs) {
      AsyncData(:final value) => value,
      _ => const [],
    };

    return RefreshIndicator(
      onRefresh: _load,
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Icon(Icons.inbox_outlined, size: 20, color: context.colors.primary),
                const SizedBox(width: 8),
                Text(
                  l.inboxTitle,
                  style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 8),
                CountBadge(total ?? 0),
                const Spacer(),
                if (documents.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _markAllDone(context, documents),
                    icon: const Icon(Icons.check_all_outlined, size: 18),
                    label: Text(l.inboxMarkAllDone),
                  ),
              ],
            ),
          ),
          // Content
          Expanded(
            child: switch (inboxDocs) {
              AsyncData(:final docs) => _buildContent(context, docs, hasTag ?? false),
              AsyncError() => ErrorView(
                error: ApiException(ApiErrorKind.network),
                onRetry: _load,
              ),
              _ => const Center(child: CircularProgressIndicator()),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context, List<Document> docs, bool hasTag) {
    final l = context.l10n;

    if (!hasTag) {
      return EmptyState(
        icon: Icons.inbox_outlined,
        title: l.inboxEmptyTitle,
        message: l.inboxEmptyNoInboxTag,
      );
    }
    if (docs.isEmpty) {
      return EmptyState(
        icon: Icons.task_alt,
        title: l.inboxEmptyTitle,
        message: l.inboxEmptyMessage,
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: docs.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final doc = docs[index];
        return SwipeableCard(
          onSwipeRight: () => _markDone(context, doc),
          onSwipeLeft: () => _deleteDoc(context, doc),
          child: DocumentCard(
            document: doc,
            onTap: () {
              StatefulNavigationShell.maybeOf(context)?.goBranch(1);
              context.go('${Routes.documents}/${doc.id}');
            },
          ),
        );
      },
    );
  }

  void _markDone(BuildContext context, Document doc) async {
    final l = context.l10n;
    final stats = ref.watch(statisticsProvider);
    final client = ref.read(clientProvider);
    try {
      // Remove all inbox tags from the document
      await client.bulkEdit([doc.id], 'modify_tags', {
        'add': [],
        'remove': stats.data.inboxTags,
      });
      // Show undo snackbar
      showSnack(
        context,
        l.inboxSwipeRight,
        action: SnackBarAction(
          label: l.inboxUndo,
          onPressed: () async {
            // Re-add inbox tags
            await client.bulkEdit([doc.id], 'add_tag', {'tags': stats.data.inboxTags});
            if (mounted) _load();
          },
        ),
      );
      if (mounted) _load();
    } catch (e) {
      showErrorSnack(context, e);
    }
  }

  void _deleteDoc(BuildContext context, Document doc) async {
    final l = context.l10n;
    final confirmed = await confirmDialog(
      context,
      title: l.actionDelete,
      message: l.inboxDeleteConfirm,
      confirmLabel: l.actionDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    final client = ref.read(clientProvider);
    try {
      await client.deleteDocument(doc.id);
      if (mounted) _load();
    } catch (e) {
      showErrorSnack(context, e);
    }
  }

  Future<void> _markAllDone(BuildContext context, List<Document> docs) async {
    final l = context.l10n;
    final stats = ref.watch(statisticsProvider);
    final confirmed = await confirmDialog(
      context,
      title: l.inboxMarkAllDone,
      message: l.inboxMarkAllDoneConfirm(count: docs.length),
      confirmLabel: l.actionOk,
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    final client = ref.read(clientProvider);
    try {
      final ids = docs.map((d) => d.id).toList();
      await client.bulkEdit(ids, 'modify_tags', {
        'add': [],
        'remove': stats.data.inboxTags,
      });
      if (mounted) _load();
    } catch (e) {
      showErrorSnack(context, e);
    }
  }
}

/// Card that supports swipe right (mark done) and swipe left (delete).
class SwipeableCard extends StatefulWidget {
  const SwipeableCard({
    super.key,
    required this.child,
    required this.onSwipeRight,
    required this.onSwipeLeft,
  });

  final Widget child;
  final VoidCallback onSwipeRight;
  final VoidCallback onSwipeLeft;

  @override
  State<SwipeableCard> createState() => _SwipeableCardState();
}

class _SwipeableCardState extends State<SwipeableCard> {
  double _offset = 0;
  static const _threshold = 100.0;

  @override
  Widget build(BuildContext context) {
    final isRight = _offset > 0;
    final isLeft = _offset < 0;
    final progress = _offset.abs().clamp(0.0, 1.0);

    return GestureDetector(
      onPanUpdate: (details) {
        setState(() {
          _offset = details.delta.dx;
        });
      },
      onPanEnd: (details) {
        if (_offset.abs() > _threshold) {
          setState(() => _offset = _offset > 0 ? _threshold : -_threshold);
          Future.delayed(const Duration(milliseconds: 200), () {
            if (mounted) {
              setState(() => _offset = 0);
              if (_offset > 0) {
                widget.onSwipeRight();
              } else {
                widget.onSwipeLeft();
              }
            }
          });
        } else {
          setState(() => _offset = 0);
        }
      },
      child: Transform.translate(
        offset: Offset(_offset, 0),
        child: Stack(
          children: [
            widget.child,
            if (isRight)
              Positioned.fill(
                child: Container(
                  color: Colors.green.withValues(alpha: 0.3 * progress),
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check, color: Colors.green, size: 32 * progress),
                        const SizedBox(width: 8),
                        Text(
                          'Done',
                          style: TextStyle(color: Colors.green, fontSize: 24 * progress),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (isLeft)
              Positioned.fill(
                child: Container(
                  color: Colors.red.withValues(alpha: 0.3 * progress),
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.delete, color: Colors.red, size: 32 * progress),
                        const SizedBox(width: 8),
                        Text(
                          'Delete',
                          style: TextStyle(color: Colors.red, fontSize: 24 * progress),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
