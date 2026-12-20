import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/document_query.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../documents/document_results.dart';

final _suggestions = FutureProvider.autoDispose.family<List<String>, String>(
  (ref, text) => ref.watch(clientProvider).autocomplete(text, limit: 8),
  retry: (_, _) => null,
);

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initialQuery});
  final String? initialQuery;
  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final input = TextEditingController(text: widget.initialQuery);
  late String term = input.text.trim();
  late final historyKey = 'docs.recent.${ref.read(activeAccountProvider).id}';
  late final prefs = ref.read(sharedPreferencesProvider);
  late List<String> history = prefs.getStringList(historyKey) ?? [];
  bool simple = false;
  bool typing = false;
  Timer? timer;
  @override
  void dispose() {
    timer?.cancel();
    input.dispose();
    super.dispose();
  }

  void remember(String value) {
    if (value.isEmpty) return;
    history = [value, ...history.where((s) => s != value).take(19)];
    prefs.setStringList(historyKey, history);
  }

  void submit(String value) {
    timer?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      input.text = term = value.trim();
      typing = false;
      remember(term);
    });
  }

  void change(String text) {
    timer?.cancel();
    if (text.trim().isEmpty) {
      setState(() {
        term = '';
        typing = false;
      });
      return;
    }
    timer = Timer(
      const Duration(milliseconds: 330),
      () => setState(() {
        typing = true;
        term = text.trim();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final choices = typing && !simple && term.isNotEmpty
        ? ref.watch(_suggestions(term)).value ?? <String>[]
        : <String>[];
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: input,
          autofocus: term.isEmpty,
          textInputAction: TextInputAction.search,
          onChanged: change,
          onSubmitted: submit,
          decoration: InputDecoration(
            hintText: l.docsSearch,
            suffixIcon: IconButton(
              tooltip: l.docsClear,
              icon: const Icon(Icons.clear),
              onPressed: () {
                input.clear();
                change('');
              },
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            SwitchListTile(
              title: Text(l.docsTextOnlyMode),
              value: simple,
              onChanged: (v) => setState(() => simple = v),
            ),
            if (choices.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  spacing: 8,
                  children: [
                    for (final suggestion in choices)
                      ActionChip(
                        label: Text(suggestion),
                        onPressed: () {
                          final end = term.lastIndexOf(' ');
                          submit(end == -1 ? suggestion : term.substring(0, end + 1) + suggestion);
                        },
                      ),
                  ],
                ),
              ),
            Expanded(
              child: term.isNotEmpty
                  ? DocumentResults(
                      query: DocumentQuery(
                        text: term,
                        fullText: !simple,
                        sortField: simple ? SortField.created : SortField.score,
                      ),
                      onTap: (doc) {
                        remember(term);
                        context.push(Routes.document(doc.id));
                      },
                    )
                  : history.isEmpty
                  ? ListView(
                      children: [EmptyState(icon: Icons.manage_search, title: l.docsSearch)],
                    )
                  : ListView(
                      children: [
                        ListTile(
                          title: Text(l.docsRecentSearches),
                          trailing: IconButton(
                            tooltip: l.docsClearSearches,
                            icon: const Icon(Icons.delete_sweep_outlined),
                            onPressed: () {
                              setState(() => history = []);
                              prefs.remove(historyKey);
                            },
                          ),
                        ),
                        for (final item in history)
                          ListTile(leading: const Icon(Icons.history), title: Text(item), onTap: () => submit(item)),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
