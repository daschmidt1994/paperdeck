import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';

final _trash = FutureProvider.autoDispose.family<Paginated<Document>, int>(
  (ref, page) => ref.watch(clientProvider).trash(page: page),
);

enum _Action { restore, delete, empty }

class TrashScreen extends ConsumerWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Drop selections if the session changes while a confirmation is open.
    return _TrashPage(key: ObjectKey(ref.watch(clientProvider)));
  }
}

class _TrashPage extends ConsumerStatefulWidget {
  const _TrashPage({super.key});

  @override
  ConsumerState<_TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends ConsumerState<_TrashPage> {
  int _page = 1;
  bool _busy = false;
  final _selected = <int>{};

  void _go(int page) => setState(() {
    _selected.clear();
    _page = page;
  });

  Future<void> _act(_Action action) async {
    final client = ref.read(clientProvider);
    final ids = action == _Action.empty ? <int>[] : _selected.toList();
    // An empty ID list means the entire trash on the server.
    if (_busy || (ids.isEmpty && action != _Action.empty)) return;
    final l = context.l10n;
    final restore = action == _Action.restore;
    final ok = await confirmDialog(
      context,
      title: switch (action) {
        _Action.restore => l.settingsTrashRestoreConfirm('${ids.length}'),
        _Action.delete => l.settingsTrashDeleteConfirm('${ids.length}'),
        _Action.empty => l.settingsTrashEmptyConfirm,
      },
      message: restore ? null : l.settingsTrashEmptyConfirmMessage,
      confirmLabel: restore ? l.settingsRestore : l.actionDelete,
      destructive: !restore,
    );
    if (!ok || !mounted || ref.read(clientProvider) != client) return;
    setState(() => _busy = true);
    try {
      await client.trashAction(restore ? 'restore' : 'empty', documents: ids);
      if (!mounted) return;
      invalidateMetadata(ref.invalidate);
      ref.invalidate(_trash);
      _go(1);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final result = ref.watch(_trash(_page));
    final ready = !result.isLoading && !result.hasError && !_busy;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.settingsTrash),
        actions: [
          if (_selected.isNotEmpty) ...[
            CountBadge(_selected.length),
            IconButton(
              tooltip: l.settingsRestore,
              icon: const Icon(Icons.restore),
              onPressed: ready ? () => _act(_Action.restore) : null,
            ),
            IconButton(
              tooltip: l.settingsDeleteSelected,
              icon: Icon(Icons.delete_forever_outlined, color: context.colors.error),
              onPressed: ready ? () => _act(_Action.delete) : null,
            ),
          ] else if (result.value?.results.isNotEmpty == true)
            IconButton(
              tooltip: l.settingsEmptyTrash,
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: ready ? () => _act(_Action.empty) : null,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_busy) const LinearProgressIndicator(),
            Expanded(
              child: AsyncView(
                value: result,
                onRetry: () => ref.invalidate(_trash(_page)),
                data: (data) => RefreshIndicator(
                  onRefresh: () async {
                    if (!ready) return;
                    _go(_page);
                    try {
                      ref.invalidate(_trash(_page));
                      await ref.read(_trash(_page).future);
                    } catch (_) {
                      // AsyncView displays the provider error and a retry action.
                    }
                  },
                  child: CustomScrollView(
                    key: ValueKey(_page),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (data.results.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: EmptyState(icon: Icons.delete_outline, title: l.settingsNoTrash),
                        )
                      else
                        SliverList.builder(
                          itemCount: data.results.length,
                          itemBuilder: (_, i) {
                            final doc = data.results[i];
                            return CheckboxListTile(
                              value: _selected.contains(doc.id),
                              onChanged: ready
                                  ? (checked) => setState(() {
                                      if (checked == true) {
                                        _selected.add(doc.id);
                                      } else {
                                        _selected.remove(doc.id);
                                      }
                                    })
                                  : null,
                              title: Text(doc.title),
                              subtitle: Text('#${doc.id}  ${formatDate(context, doc.created)}'),
                              secondary: const Icon(Icons.description_outlined),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_page > 1 || result.value?.hasMore == true)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: context.l10n.settingsTrashPreviousPage,
                    onPressed: !_busy && _page > 1 ? () => _go(_page - 1) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('$_page'),
                  IconButton(
                    tooltip: context.l10n.settingsTrashNextPage,
                    onPressed: ready && result.value!.hasMore ? () => _go(_page + 1) : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
