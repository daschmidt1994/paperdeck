import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/accounts/session.dart';
import '../../../core/api/document_query.dart';
import '../../../core/api/models.dart';
import '../../../core/data/repository.dart';
import '../../../core/widgets/common.dart';
import '../documents/custom_field_utils.dart' show formatCustomFieldValue;
import '../documents/document_detail_screen.dart';
import 'custom_field_utils.dart' as _cfu;

// ──────────────── providers ────────────────

final recentSearchesProvider = FutureProvider<List<String>>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getStringList('recent_searches') ?? const [];
});

Future<void> _addRecentSearch(String query) async {
  if (query.trim().isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  final existing = (prefs.getStringList('recent_searches') ?? []).where((s) => s != query.trim()).toList();
  await prefs.setStringList('recent_searches', [query.trim(), ...existing.take(19)]);
}

Future<void> _clearRecentSearches() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove('recent_searches');
}

final autocompleteSuggestionsProvider = FutureProvider.family<List<String>, String>((ref, term) {
  if (term.isEmpty) return AsyncValue.data(const []);
  return ref.read(clientProvider).autocomplete(term, limit: 8).then(AsyncValue.data);
});

// ──────────────── screen ────────────────

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<Document> _results = [];
  bool _loading = false;
  ApiException? _error;
  bool _titleContentOnly = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _searchCtrl.text = widget.initialQuery!;
      _performSearch(widget.initialQuery!, loadMore: false);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _onSearchChanged(String text) async {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _performSearch(text.trim(), loadMore: false);
    });
  }

  Future<void> _performSearch(String query, {bool loadMore = true}) async {
    if (query.isEmpty) {
      setState(() {
        _results = [];
        _loading = false;
      });
      return;
    }

    if (!loadMore) {
      setState(() {
        _loading = true;
        _results = [];
        _error = null;
      });
    }

    try {
      final client = ref.read(clientProvider);
      final q2 = DocumentQuery(text: query, fullText: !_titleContentOnly, sortField: SortField.score, sortReverse: true);
      final result = await client.documents(q2, page: 1, pageSize: 50);
      await _addRecentSearch(query);

      setState(() {
        _results = result.results;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
        showErrorSnack(context, e);
      }
    }
  }

  void _toggleTitleContentMode() {
    setState(() => _titleContentOnly = !_titleContentOnly);
    if (_searchCtrl.text.isNotEmpty) _performSearch(_searchCtrl.text);
  }

  String _stripHtml(String html) {
    return html.replaceAll(RegExp(r'<[^>]*>|&nbsp;'), '')
        .replaceAll('&mdash;', '—').replaceAll('&quot;', '"')
        .replaceAll('&amp;', '&').replaceAll('&lt;', '<').replaceAll('&gt;', '>');
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final term = _searchCtrl.text.trim();

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _searchCtrl,
          autofocus: widget.initialQuery == null,
          decoration: InputDecoration(hintText: l.actionSearch, border: InputBorder.none, isDense: true),
          style: context.text.headlineSmall,
          onChanged: _onSearchChanged,
          textInputAction: TextInputAction.search,
          onSubmitted: (v) => _performSearch(v.trim()),
        ),
        actions: [
          if (term.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () {
                _searchCtrl.clear();
                setState(() => _results = []);
              },
            ),
        ],
      ),
      body: Column(
        children: [
          // Autocomplete dropdown
          if (term.isNotEmpty)
            Material(
              elevation: 4,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ref.watch(autocompleteSuggestionsProvider(term)).maybeWhen(
                      data: (suggestions) {
                        if (suggestions.isEmpty) return const SizedBox.shrink();
                        return ListView.separated(
                          shrinkWrap: true,
                          itemCount: suggestions.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (ctx, i) => ListTile(
                            title: Text(suggestions[i]),
                            onTap: () {
                              _searchCtrl.text = suggestions[i];
                              _performSearch(suggestions[i]);
                            },
                          ),
                        );
                      },
                      orElse: () => const SizedBox.shrink(),
                    ),
                    SwitchListTile(
                      title: Text(l.docsTextOnlyMode),
                      value: _titleContentOnly,
                      onChanged: (_) => _toggleTitleContentMode(),
                    ),
                  ],
                ),
              ),
            ),

          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? ErrorView(error: _error!)
                    : _results.isEmpty && term.isNotEmpty
                        ? EmptyState(icon: Icons.search_off_outlined, title: l.noResults, message: 'No documents found matching "$term".')
                        : _results.isEmpty
                            ? _buildRecentSearches()
                            : ListView.builder(
                                itemCount: _results.length,
                                padding: const EdgeInsets.all(8),
                                itemBuilder: (ctx, i) {
                                  final doc = _results[i];
                                  String? highlight = null;
                                  if (doc.searchHit != null && doc.searchHit!.highlights != null) {
                                    highlight = _stripHtml(doc.searchHit!.highlights!);
                                  }
                                  return DocumentCard(
                                    document: doc,
                                    mode: DocumentViewMode.detailed,
                                    highlight: highlight,
                                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DocumentDetailScreen(documentId: doc.id))),
                                  );
                                },
                              ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentSearches() {
    return ref.watch(recentSearchesProvider).maybeWhen(
      data: (searches) {
        if (searches.isEmpty) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(l.docsRecentSearches, style: context.text.titleMedium),
                  TextButton(onPressed: _clearRecentSearches, child: Text(l.docsClearSearches)),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: searches.take(10).map((s) => InkWell(
                  onTap: () {
                    _searchCtrl.text = s;
                    _performSearch(s);
                  },
                  child: Chip(label: Text(s)),
                )).toList(),
              ),
            ],
          ),
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }
}
