import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/data/document_filter.dart';
import '../../core/data/repository.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../merge/merge_screen.dart';
import '../pages/page_actions.dart';
import 'document_files.dart';
import 'document_results.dart';
import 'filter_bottom_sheet.dart';
import 'pickers.dart';

class DocumentsScreen extends ConsumerStatefulWidget {
  const DocumentsScreen({super.key});
  @override
  ConsumerState<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends ConsumerState<DocumentsScreen> {
  late final input = TextEditingController(text: ref.read(documentQueryProvider).text);
  Timer? timer;
  final selected = <int, Document>{};
  bool busy = false;
  @override
  void dispose() {
    timer?.cancel();
    input.dispose();
    super.dispose();
  }

  void search(String text) {
    timer?.cancel();
    ref
        .read(documentQueryProvider.notifier)
        .update((q) => q.copyWith(text: text.trim(), fullText: false, moreLikeId: null));
  }

  void toggle(Document doc) {
    if (busy) return;
    FocusScope.of(context).unfocus();
    timer?.cancel();
    setState(() {
      if (selected.remove(doc.id) == null) selected[doc.id] = doc;
    });
  }

  Future<void> bulk(String method) async {
    final l = context.l10n;
    final client = ref.read(clientProvider);
    final docs = selected.values.toList();
    setState(() => busy = true);
    try {
      if (method == 'merge') {
        final queued = await Navigator.of(context, rootNavigator: true).push<QueuedMerge>(
          MaterialPageRoute(builder: (_) => MergeScreen(documents: docs)),
        );
        if (!mounted || queued == null || ref.read(clientProvider) != client) return;
        setState(selected.clear);
        unawaited(trackMerge(context, ref, client, queued.taskId));
        return;
      }
      final params = <String, dynamic>{};
      if (method == 'share') {
        await DocumentFiles(ref).share(context, docs, original: true);
        return;
      } else if (method == 'reprocess') {
        // ---- pages feature: has its own confirmation and task tracking
        if (await reprocessDocuments(context, ref, docs.map((d) => d.id).toList()) && mounted) selected.clear();
        return;
        // ----
      } else if (method == 'delete') {
        if (!await confirmDialog(
          context,
          title: l.docsDeleteConfirmed,
          message: l.docsDeleteMessage(docs.length),
          destructive: true,
          confirmLabel: l.actionDelete,
        )) {
          return;
        }
      } else {
        final kind = switch (method) {
          'set_correspondent' => LabelKind.correspondent,
          'set_document_type' => LabelKind.documentType,
          'set_storage_path' => LabelKind.storagePath,
          _ => LabelKind.tag,
        };
        final lookup = await ref.read(lookupProvider.future);
        if (!mounted) return;
        final ids = await pickItems(
          context,
          kind.title(context),
          labelNames(lookup.of(kind)),
          clearable: kind != LabelKind.tag,
        );
        if (ids == null) return;
        params[kind == LabelKind.tag ? 'tag' : kind.field] = ids.firstOrNull;
      }
      if (!mounted || ref.read(clientProvider) != client) return;
      await client.bulkEdit(docs.map((d) => d.id).toList(), method, params);
      if (!mounted) return;
      selected.clear();
      invalidateDocuments(ref);
      showSnack(context, l.docsQueued);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget actions() {
    final l = context.l10n;
    final merge = selected.length >= 2 && ref.watch(clientProvider).supportsMerge;
    final methods = {
      'add_tag': l.docsAddTag,
      'remove_tag': l.docsRemoveTag,
      'set_correspondent': l.docsCorrespondent,
      'set_document_type': l.docsType,
      'set_storage_path': l.docsStoragePath,
    };
    return AppBar(
      primary: false,
      backgroundColor: context.colors.secondaryContainer,
      leading: IconButton(
        tooltip: l.actionClose,
        icon: const Icon(Icons.close),
        onPressed: busy ? null : () => setState(selected.clear),
      ),
      title: Text(l.docsMultiSelectDone(selected.length), style: context.text.titleMedium),
      actions: busy
          ? [
              const Padding(
                padding: EdgeInsets.all(14),
                child: AspectRatio(aspectRatio: 1, child: CircularProgressIndicator()),
              ),
            ]
          : [
              IconButton(
                tooltip: l.actionShare,
                onPressed: () => bulk('share'),
                icon: const Icon(Icons.share_outlined),
              ),
              IconButton(
                tooltip: l.actionDelete,
                onPressed: () => bulk('delete'),
                icon: Icon(Icons.delete_outline, color: context.colors.error),
              ),
              PopupMenuButton<String>(
                tooltip: l.docsBulkActions,
                onSelected: bulk,
                itemBuilder: (_) => [
                  if (merge)
                    PopupMenuItem(
                      value: 'merge',
                      child: Row(children: [const Icon(Icons.merge), const SizedBox(width: 12), Text(l.mergeTitle)]),
                    ),
                  for (final e in methods.entries) PopupMenuItem(value: e.key, child: Text(e.value)),
                  // ---- pages feature
                  if (selected.values.every((d) => d.userCanChange))
                    PopupMenuItem(value: 'reprocess', child: Text(l.pagesReprocess)),
                  // ----
                ],
              ),
            ],
    );
  }

  void sort(DocumentQuery query) {
    var field = query.sortField;
    var reverse = query.sortReverse;
    final l = context.l10n;
    final fields = {
      SortField.created: l.docsCreated,
      SortField.modified: l.docsModified,
      SortField.added: l.docsAdded,
      SortField.title: l.docsTitleLabel,
      SortField.correspondent: l.docsCorrespondent,
      SortField.documentType: l.docsType,
      SortField.asn: l.docsAsn,
      SortField.pageCount: l.docsPageCount,
      if (query.fullText || query.moreLikeId != null) SortField.score: l.docsRelevance,
    };
    documentSheet<void>(
      context,
      StatefulBuilder(
        builder: (ctx, update) => Column(
          children: [
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(l.docsAscending)),
                ButtonSegment(value: true, label: Text(l.docsDescending)),
              ],
              selected: {reverse},
              onSelectionChanged: field == SortField.score ? null : (s) => update(() => reverse = s.first),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final e in fields.entries)
                    ListTile(
                      title: Text(e.value),
                      selected: field == e.key,
                      trailing: field == e.key ? const Icon(Icons.check) : null,
                      onTap: () => update(() => field = e.key),
                    ),
                ],
              ),
            ),
            FilledButton(
              onPressed: () {
                ref
                    .read(documentQueryProvider.notifier)
                    .update((q) => q.copyWith(sortField: field, sortReverse: reverse));
                ref
                    .read(appSettingsProvider.notifier)
                    .update((s) => s.copyWith(sortField: field, sortReverse: reverse));
                Navigator.pop(ctx);
              },
              child: Text(l.actionApply),
            ),
          ],
        ),
      ),
    );
  }

  void savedViews() {
    documentSheet<void>(
      context,
      Consumer(
        builder: (ctx, ref, _) {
          return AsyncView(
            value: ref.watch(savedViewsProvider),
            onRetry: () => ref.invalidate(savedViewsProvider),
            data: (views) {
              if (views.data.isEmpty) {
                return EmptyState(icon: Icons.bookmarks_outlined, title: ctx.l10n.homeNoSavedViews);
              }
              return ListView(
                children: [
                  SectionHeader(ctx.l10n.docsSavedViews),
                  if (views.fromCache) OfflineBanner(updatedAt: views.updatedAt),
                  for (final view in views.data)
                    ListTile(
                      leading: const Icon(Icons.bookmark_border),
                      title: Text(view.name),
                      onTap: () {
                        final unsupported = <int>[];
                        ref
                            .read(documentQueryProvider.notifier)
                            .set(DocumentQuery.fromSavedView(view, unsupported: unsupported));
                        Navigator.pop(ctx);
                        if (unsupported.isNotEmpty) {
                          showSnack(context, context.l10n.docsUnsupported);
                        }
                      },
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget toolbar(DocumentQuery query, DocumentViewMode mode) {
    final l = context.l10n;
    final modes = {
      DocumentViewMode.detailed: (l.docsDetailed, Icons.view_agenda_outlined),
      DocumentViewMode.compact: (l.docsCompact, Icons.view_list_outlined),
      DocumentViewMode.grid: (l.docsGrid, Icons.grid_view),
    };
    final count = query.activeFilterCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 0, 0),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: SearchBar(
              controller: input,
              hintText: l.docsSearchHint,
              leading: const Icon(Icons.search),
              textInputAction: TextInputAction.search,
              onSubmitted: search,
              onChanged: (v) {
                timer?.cancel();
                timer = Timer(const Duration(milliseconds: 350), () => search(v));
              },
              trailing: [
                ValueListenableBuilder(
                  valueListenable: input,
                  builder: (_, v, _) => v.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          tooltip: l.docsClear,
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            input.clear();
                            search('');
                          },
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                ActionChip(
                  avatar: Icon(modes[mode]!.$2),
                  label: Text(modes[mode]!.$1),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (ctx) => SafeArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final e in modes.entries)
                            ListTile(
                              leading: Icon(e.value.$2),
                              title: Text(e.value.$1),
                              selected: e.key == mode,
                              onTap: () {
                                ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(viewMode: e.key));
                                Navigator.pop(ctx);
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                ActionChip(
                  avatar: Icon(query.sortReverse ? Icons.south : Icons.north),
                  label: Text(l.docsSortField),
                  onPressed: () => sort(query),
                ),
                ActionChip(
                  avatar: const Icon(Icons.tune),
                  label: Text(count == 0 ? l.actionFilter : '${l.actionFilter} ($count)'),
                  onPressed: () => documentSheet<void>(context, const FilterBottomSheet()),
                ),
                if (query.isFiltered)
                  ActionChip(
                    avatar: const Icon(Icons.clear),
                    label: Text(l.actionReset),
                    onPressed: ref.read(documentQueryProvider.notifier).reset,
                  ),
                ActionChip(
                  avatar: const Icon(Icons.bookmarks_outlined),
                  label: Text(l.docsSavedViews),
                  onPressed: savedViews,
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(documentQueryProvider);
    final mode = ref.watch(appSettingsProvider.select((s) => s.viewMode));
    ref.listen(documentQueryProvider, (_, q) {
      timer?.cancel();
      if (input.text.trim() != q.text) input.text = q.text;
      selected.clear();
    });
    ref.listen(activeAccountProvider.select((a) => a.id), (_, _) {
      timer?.cancel();
      input.clear();
      setState(selected.clear);
      ref.invalidate(documentQueryProvider);
    });
    return PopScope(
      canPop: selected.isEmpty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !busy) setState(selected.clear);
      },
      child: Column(
        children: [
          if (selected.isNotEmpty) actions() else toolbar(query, mode),
          Expanded(
            child: DocumentResults(
              query: query,
              mode: mode,
              selected: selected.keys.toSet(),
              quickEdit: selected.isEmpty,
              onLongPress: toggle,
              onTap: (doc) {
                if (selected.isNotEmpty) {
                  toggle(doc);
                } else {
                  context.push(Routes.document(doc.id), extra: doc.modified?.toIso8601String() ?? '');
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
