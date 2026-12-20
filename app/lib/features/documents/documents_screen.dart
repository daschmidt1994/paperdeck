import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/accounts/session.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/api/document_query.dart';
import '../../../core/api/models.dart';
import '../../../core/data/document_filter.dart';
import '../../../core/data/repository.dart';
import '../../../core/storage/app_settings.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/document_card.dart';
import 'document_detail_screen.dart';
import 'filter_bottom_sheet.dart';

// ──────────────── providers ────────────────

/// Loads documents for a query/page combo. Returns the full Paginated result.
final documentsPageProvider = FutureProvider.family<Paginated<Document>, DocumentQuery>((ref, query) {
  return ref.read(clientProvider).documents(query, page: 1, pageSize: 25);
});

final documentsPageNProvider =
    FutureProvider.family<Paginated<Document>, (DocumentQuery query, int page)>((ref, arg) {
  return ref.read(clientProvider).documents(arg.$1, page: arg.$2, pageSize: 25);
});

/// Total count provider - used to check if more pages exist.
final documentCountProvider = FutureProvider.family<int, DocumentQuery>((ref, query) {
  return ref.read(clientProvider).countDocuments(query);
});

// ──────────────── screen ────────────────

class DocumentsScreen extends ConsumerStatefulWidget {
  const DocumentsScreen({super.key});

  @override
  ConsumerState<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends ConsumerState<DocumentsScreen> {
  String _searchText = '';
  Timer? _searchDebounce;
  final ScrollController _scrollController = ScrollController();
  int _page = 1;
  DocumentViewMode _viewMode = DocumentViewMode.detailed;
  Set<int> _selected = {};
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _viewMode = ref.read(appSettingsProvider).viewMode;
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  DocumentQuery get _query {
    var q = ref.read(documentQueryProvider);
    if (_searchText.isNotEmpty) {
      q = q.copyWith(text: _searchText, fullText: false);
    }
    return q;
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      setState(() {
        _searchText = value.trim();
        _page = 1;
      });
    });
  }

  void _onScroll() {
    if (_loadingMore || _scrollController.position.maxScrollExtent <= 0) return;
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent * 0.85) {
      _loadMore();
    }
  }

  Future<void> _loadMore() async {
    setState(() => _loadingMore = true);
    _page++;
    try {
      await ref.read(documentsPageNProvider((_query, _page)).future);
    } on ApiException catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
    if (mounted) setState(() => _loadingMore = false);
  }

  Future<void> _refresh() async {
    setState(() {
      _page = 1;
      _selected.clear();
    });
    try {
      await ref.read(documentsPageNProvider((_query, 1)).future);
    } on ApiException catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
    if (mounted) setState(() {});
  }

  void _setViewMode(DocumentViewMode mode) {
    ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(viewMode: mode));
    setState(() => _viewMode = mode);
  }

  void _toggleSelection(Document doc) {
    setState(() {
      if (_selected.contains(doc.id)) {
        _selected.remove(doc.id);
      } else {
        _selected.add(doc.id);
      }
    });
  }

  void _showSortSheet(BuildContext context) {
    final settings = ref.read(appSettingsProvider);
    showDialog(
      context: context,
      builder: (dialogCtx) => SimpleDialog(
        title: Text(context.l10n.docsSortField),
        children: [
          for (final f in SortField.values)
            RadioListTile<SortField>(
              title: Text(f.name),
              value: f,
              groupValue: settings.sortField,
              onChanged: (v) {
                ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(sortField: v));
                Navigator.pop(dialogCtx);
              },
            ),
        ],
      ),
    );
  }

  void _showFilterSheet() {
    showModalBottomSheet(context: context, builder: (_) => const FilterBottomSheet());
  }

  Future<void> _bulkTagAction(bool add) async {
    final method = add ? 'add_tag' : 'remove_tag';
    final client = ref.read(clientProvider);
    try {
      await client.bulkEdit(_selected.toList(), method, {});
      invalidateMetadata(ref.invalidate);
      setState(() => _selected.clear());
    } on ApiException catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> _bulkDelete() async {
    final confirmed = await confirmDialog(
      context,
      title: context.l10n.docsDeleteConfirmed,
      message: 'Delete ${_selected.length} document(s)?',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final client = ref.read(clientProvider);
    try {
      await client.bulkEdit(_selected.toList(), 'delete', {});
      invalidateMetadata(ref.invalidate);
      if (mounted) setState(() => _selected.clear());
    } on ApiException catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  void _openSearchDialog() {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final controller = TextEditingController(text: _searchText);
        return AlertDialog(
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(hintText: context.l10n.docsSearchHint),
            textInputAction: TextInputAction.search,
            onSubmitted: (val) {
              setState(() {
                _searchText = val.trim();
                _page = 1;
              });
              Navigator.pop(dialogCtx);
            },
          ),
          actions: [
            TextButton(
              onPressed: () {
                setState(() {
                  _searchText = '';
                  _page = 1;
                });
                Navigator.pop(dialogCtx);
              },
              child: Text(context.l10n.actionClose),
            ),
            FilledButton(
              onPressed: () {
                setState(() {
                  _searchText = controller.text.trim();
                  _page = 1;
                });
                Navigator.pop(dialogCtx);
              },
              child: Text(context.l10n.actionSearch),
            ),
          ],
        );
      },
    );
  }

  /// Check if we can load more pages.
  bool _canLoadMore() {
    // We track loaded count vs total
    return !_loadingMore;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final query = _query;
    final isFiltered = _searchText.isNotEmpty || query.activeFilterCount > 0;
    final settings = ref.watch(appSettingsProvider);

    // Load first page
    final page1 = ref.watch(documentsPageProvider(query));
    // Count for pagination check
    final countFut = ref.watch(documentCountProvider(query));

    return Scaffold(
      appBar: AppBar(
        title: Text(l.docsTitle),
        flexibleSpace: _selected.isNotEmpty
            ? Container(
                color: context.colors.primaryContainer,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${context.l10n.docsMultiSelectDone(_selected.length)}',
                        style: context.text.titleLarge?.copyWith(color: context.colors.onPrimaryContainer),
                      ),
                    ),
                    FilledButton.tonal(onPressed: () => _bulkTagAction(true), child: Text(l.docsAddTags)),
                    FilledButton.tonal(onPressed: () => _bulkTagAction(false), child: Text(l.docsRemoveTags)),
                    FilledButton(onPressed: () => _bulkDelete(), child: Text(l.actionDelete)),
                  ],
                ),
              )
            : null,
      ),
      body: Column(
        children: [
          // Rounded search field
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                hintText: l.docsSearchHint,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchText.isNotEmpty
                    ? IconButton(icon: const Icon(Icons.clear), onPressed: () {
                        setState(() {
                          _searchText = '';
                          _page = 1;
                        });
                      })
                    : null,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                filled: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onChanged: _onSearchChanged,
            ),
          ),

          // Chip row
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: l.actionSearch,
                  icon: const Icon(Icons.search, size: 20),
                  onPressed: _openSearchDialog,
                ),
                ...DocumentViewMode.values.map(
                  (mode) => Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: ChoiceChip(
                      label: Text(mode.name),
                      selected: _viewMode == mode,
                      onSelected: (_) => _setViewMode(mode),
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => _showSortSheet(context),
                  child: Chip(
                    label: Text('${l.docsSortField}: ${settings.sortField.name}'),
                    avatar: const Icon(Icons.sort, size: 16),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: isFiltered ? _showFilterSheet : null,
                  child: Chip(
                    label: Text(isFiltered ? '${query.activeFilterCount} ${l.docsFilterApplied}' : l.docsFilterApplied),
                    avatar: const Icon(Icons.filter_list, size: 16),
                  ),
                ),
                if (isFiltered) ...[
                  const SizedBox(width: 4),
                  FilledButton.tonal(
                    onPressed: () {
                      ref.read(documentQueryProvider.notifier).reset();
                      setState(() {
                        _searchText = '';
                        _page = 1;
                      });
                    },
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)),
                    child: Text(l.docsReset),
                  ),
                ],
                const SizedBox(width: 8),
              ],
            ),
          ),

          // Saved views
          ref.watch(savedViewsProvider).maybeWhen(
            data: (cached) {
              final views = cached.data;
              if (views.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: views.map((view) {
                  return InkWell(
                    onTap: () {
                      ref.read(documentQueryProvider.notifier).set(DocumentQuery.fromSavedView(view));
                    },
                    child: Chip(
                      label: Text(view.name),
                      avatar: const Icon(Icons.bookmark_border, size: 14),
                    ),
                  );
                }).toList()),
            },
            orElse: () => const SizedBox.shrink(),
          ),

                // Count header
                countFut.maybeWhen(
                  data: (total) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text('$total ${l.docsViewCount(total, total == 1 ? '' : 's')}',
                  style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant)),
            ),
            orElse: () => const SizedBox(height: 24),
          ),

          // Document list
          Expanded(
            child: page1.when(
              data: (docs) {
                final allDocs = docs.results;

                if (allDocs.isEmpty) {
                  if (isFiltered) {
                    return EmptyState(
                      icon: Icons.search_off_outlined,
                      title: l.docsNoResults,
                      message: l.docsEmptyArchive,
                    );
                  }
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(l.emptyTitle, style: context.text.headlineSmall),
                    ),
                  );
                }

                if (_viewMode == DocumentViewMode.grid) {
                  return GridView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(8),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                    ),
                    itemCount: allDocs.length + (_loadingMore && _page > 1 ? 1 : 0),
                    itemBuilder: (ctx, i) {
                      if (i >= allDocs.length) return _buildLoadingIndicator();
                      final doc = allDocs[i];
                      return DocumentCard(
                        document: doc,
                        mode: DocumentViewMode.grid,
                        selected: _selected.contains(doc.id),
                        onTap: () => _navigateDetail(doc),
                        onLongPress: () => _toggleSelection(doc),
                      );
                    },
                  );
                }

                return RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView.separated(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(8),
                    itemCount: allDocs.length + (_loadingMore && _page > 1 ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (ctx, i) {
                      if (i >= allDocs.length) return _buildLoadingIndicator();
                      final doc = allDocs[i];
                      return Card(
                        color: _selected.contains(doc.id) ? context.colors.secondaryContainer : null,
                        child: InkWell(
                          onTap: () => _navigateDetail(doc),
                          onLongPress: () => _toggleSelection(doc),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: DocumentCard(
                              document: doc,
                              mode: _viewMode,
                              selected: _selected.contains(doc.id),
                              trailing: _viewMode == DocumentViewMode.compact
                                  ? IconButton(
                                      icon: const Icon(Icons.more_vert, size: 20),
                                      onPressed: () => _navigateDetail(doc),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ErrorView(error: e, onRetry: _refresh),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingIndicator() {
    if (!_loadingMore) return const SizedBox.shrink();
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 16),
      child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
    );
  }

  void _navigateDetail(Document doc) {
    if (_selected.isNotEmpty) {
      _toggleSelection(doc);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DocumentDetailScreen(documentId: doc.id)),
    );
  }
}
