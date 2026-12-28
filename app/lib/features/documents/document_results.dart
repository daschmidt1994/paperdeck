import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/document_card.dart';
import 'quick_edit_sheet.dart';

final documentsPageProvider = FutureProvider.autoDispose.family<Cached<Paginated<Document>>, (String, DocumentQuery)>((
  ref,
  key,
) {
  final (account, q) = key;
  // Riverpod can refresh the previous search while the account switch rebuilds the shell.
  if (account != ref.watch(activeAccountProvider).id) throw ApiException(ApiErrorKind.cancelled);
  final client = ref.watch(clientProvider);
  final token = CancelToken();
  ref.onDispose(token.cancel);
  return cachedFetch(
    ref,
    key: 'docs.${q.cacheKey}',
    fetch: () => client.documents(q, pageSize: 25, summaryOnly: true, cancelToken: token),
    encode: (page) => {
      'count': page.count,
      'results': [
        for (final doc in page.results)
          {
            ...(doc.toJson()..remove('content')),
            if (doc.searchHit != null) '__search_hit__': {'highlights': doc.searchHit!.highlights},
          },
      ],
    },
    decode: (v) => Paginated.fromJson(v as Map<String, dynamic>, Document.fromJson),
  );
}, retry: (_, _) => null);

void invalidateDocuments(WidgetRef ref) {
  ref.invalidate(documentsPageProvider);
  ref.invalidate(statisticsProvider);
}

String? plainHighlight(String? html) => html
    ?.replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .trim();

class DocumentResults extends ConsumerWidget {
  const DocumentResults({
    super.key,
    required this.query,
    required this.onTap,
    this.onLongPress,
    this.selected = const {},
    this.mode = DocumentViewMode.detailed,
    this.hero = true,
    this.quickEdit = true,
    this.enabled,
  });
  final DocumentQuery query;
  final bool quickEdit;
  final ValueChanged<Document> onTap;
  final ValueChanged<Document>? onLongPress;
  final Set<int> selected;
  final DocumentViewMode mode;
  final bool hero;

  /// Documents it rejects are greyed out and cannot be tapped (pick mode).
  final bool Function(Document)? enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = documentsPageProvider((ref.watch(activeAccountProvider).id, query));
    final page = ref.watch(provider);
    Future<void> refresh() async {
      try {
        ref.invalidate(provider);
        await ref.read(provider.future);
      } catch (_) {
        /* Rendered by AsyncView. */
      }
    }

    return RefreshIndicator(
      onRefresh: refresh,
      child: AsyncView(
        value: page,
        onRetry: refresh,
        data: (first) => _Pages(key: ObjectKey(first), first: first, options: this),
      ),
    );
  }
}

// A new first page (refresh or query change) discards the entire pagination cursor.
class _Pages extends ConsumerStatefulWidget {
  const _Pages({super.key, required this.first, required this.options});
  final Cached<Paginated<Document>> first;
  final DocumentResults options;
  @override
  ConsumerState<_Pages> createState() => _PagesState();
}

class _PagesState extends ConsumerState<_Pages> {
  late final docs = [...widget.first.data.results];
  late bool more = widget.first.data.hasMore;
  int page = 1;
  Object? error;
  final token = CancelToken();
  bool loading = false;

  @override
  void dispose() {
    token.cancel();
    super.dispose();
  }

  Future<void> next() async {
    if (loading || !more || !mounted) return;
    loading = true;
    try {
      final result = await ref
          .read(clientProvider)
          .documents(widget.options.query, page: page + 1, pageSize: 25, summaryOnly: true, cancelToken: token);
      if (!mounted) return;
      final ids = docs.map((d) => d.id).toSet();
      setState(() {
        docs.addAll(result.results.where((d) => ids.add(d.id)));
        more = result.hasMore && result.results.isNotEmpty;
        page++;
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    final grid = options.mode == DocumentViewMode.grid;
    final l = context.l10n;
    Widget card(BuildContext context, int index) {
      final d = docs[index];
      final enabled = options.enabled?.call(d) ?? true;
      final child = Padding(
        padding: EdgeInsets.only(bottom: grid ? 0 : 8),
        child: DocumentCard(
          document: d,
          mode: options.mode,
          selected: options.selected.contains(d.id),
          hero: options.hero,
          highlight: plainHighlight(d.searchHit?.highlights),
          onTap: () => options.onTap(d),
          onLongPress: options.onLongPress == null ? null : () => options.onLongPress!(d),
          onQuickEdit: options.quickEdit && !widget.first.fromCache && d.userCanChange
              ? () async {
                  final updated = await showQuickEdit(context, d);
                  if (updated == null || !mounted) return;
                  setState(() {
                    final i = docs.indexWhere((x) => x.id == updated.id);
                    if (i >= 0) docs[i] = updated;
                  });
                  ref.invalidate(statisticsProvider);
                }
              : null,
        ),
      );
      return enabled ? child : IgnorePointer(child: Opacity(opacity: 0.38, child: child));
    }

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (widget.first.fromCache) SliverToBoxAdapter(child: OfflineBanner(updatedAt: widget.first.updatedAt)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 16, 10),
            child: Text(l.docsViewCount(widget.first.data.count), style: context.text.labelLarge),
          ),
        ),
        if (docs.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: options.query.isFiltered ? Icons.search_off : Icons.folder_open_outlined,
              title: options.query.isFiltered ? l.docsNoResults : l.docsEmptyArchive,
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: grid
                ? SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 240,
                      mainAxisExtent: 225 + MediaQuery.textScalerOf(context).scale(52),
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                    ),
                    itemCount: docs.length,
                    itemBuilder: card,
                  )
                : SliverList.builder(itemCount: docs.length, itemBuilder: card),
          ),
        if (more)
          SliverLayoutBuilder(
            builder: (context, constraints) {
              // Slivers may be laid out far beyond the viewport to estimate the scroll extent.
              if (constraints.remainingCacheExtent <= 0) return const SliverToBoxAdapter();
              if (error != null) {
                return SliverToBoxAdapter(
                  child: TextButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: Text('${errorMessage(context, error!)} · ${l.actionRetry}'),
                    onPressed: () => setState(() => error = null),
                  ),
                );
              }
              WidgetsBinding.instance.addPostFrameCallback((_) => next());
              return const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              );
            },
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}
