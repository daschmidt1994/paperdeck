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

final _suggestions = FutureProvider.autoDispose.family<List<String>, (String, String)>((ref, key) async {
  if (key.$1 != ref.watch(activeAccountProvider).id) return [];
  return ref.watch(clientProvider).autocomplete(key.$2, limit: 8);
}, retry: (_, _) => null);

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initialQuery});
  final String? initialQuery;
  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final input = TextEditingController(text: widget.initialQuery);
  late String term = input.text.trim();
  String get historyKey => 'docs.recent.${ref.read(activeAccountProvider).id}';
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
    final account = ref.watch(activeAccountProvider).id;
    ref.listen(activeAccountProvider.select((a) => a.id), (_, _) {
      timer?.cancel();
      input.clear();
      term = '';
      typing = false;
      history = prefs.getStringList(historyKey) ?? [];
    });
    final choices = typing && !simple && term.isNotEmpty
        ? ref.watch(_suggestions((account, term.split(RegExp(r'\s+')).last))).value ?? <String>[]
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
                        context.push(Routes.document(doc.id), extra: doc.modified?.toIso8601String() ?? '');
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
