import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/api/document_query.dart';
import '../../../core/api/models.dart';
import '../../../core/data/document_filter.dart';
import '../../../core/data/repository.dart';
import '../../../core/widgets/common.dart';
import '../../l10n/gen/app_localizations.dart';

class FilterBottomSheet extends ConsumerStatefulWidget {
  const FilterBottomSheet({super.key});

  @override
  ConsumerState<FilterBottomSheet> createState() => _FilterBottomSheetState();
}

class _FilterBottomSheetState extends ConsumerState<FilterBottomSheet> {
  Set<int> _tagIds = {};
  bool _tagMatchAll = true;
  Set<int> _excludedTagIds = {};
  bool _withoutTags = false;
  Set<int> _correspondentIds = {};
  Set<int> _typeIds = {};
  Set<int> _pathIds = {};
  NullFilter _inboxFilter = NullFilter.any;
  DateTime? _createdFrom;
  DateTime? _createdTo;
  String _asnText = '';
  String _searchFilter = '';

  @override
  void initState() {
    super.initState();
    final current = ref.read(documentQueryProvider);
    _tagIds = current.tagIds;
    _tagMatchAll = current.tagMatch == TagMatch.all;
    _excludedTagIds = current.excludedTagIds;
    _withoutTags = current.withoutTags;
    _correspondentIds = current.correspondentIds;
    _typeIds = current.documentTypeIds;
    _pathIds = current.storagePathIds;
    _createdFrom = current.createdFrom;
    _createdTo = current.createdTo;
    _asnText = (current.asn)?.toString() ?? '';
  }

  DocumentQuery _buildQuery() {
    return DocumentQuery(
      tagIds: _tagIds,
      tagMatch: _tagMatchAll ? TagMatch.all : TagMatch.any,
      excludedTagIds: _excludedTagIds,
      withoutTags: _withoutTags,
      correspondentIds: _correspondentIds,
      documentTypeIds: _typeIds,
      storagePathIds: _pathIds,
      inInbox: _inboxFilter != NullFilter.any ? (_inboxFilter == NullFilter.isNull ? false : null) : null,
      createdFrom: _createdFrom,
      createdTo: _createdTo,
      asn: _asnText.isEmpty ? null : int.tryParse(_asnText),
    );
  }

  void _applyFilters() {
    final newQuery = _buildQuery();
    ref.read(documentQueryProvider.notifier).update((_) => newQuery);
    if (mounted) Navigator.pop(context);
  }

  void _resetFilters() {
    setState(() {
      _tagIds = const {};
      _tagMatchAll = true;
      _excludedTagIds = const {};
      _withoutTags = false;
      _correspondentIds = const {};
      _typeIds = const {};
      _pathIds = const {};
      _inboxFilter = NullFilter.any;
      _createdFrom = null;
      _createdTo = null;
      _asnText = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lookup = ref.watch(lookupProvider);

    return Container(
      constraints: const BoxConstraints(maxHeight: 600),
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(l.actionFilter, style: context.text.titleLarge),
                Row(
                  children: [
                    TextButton(onPressed: _resetFilters, child: Text(l.actionReset)),
                    FilledButton(onPressed: _applyFilters, child: Text(l.actionApply)),
                  ],
                ),
              ],
            ),
          ),

          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                // Tags section
                ListTile(title: Text('Tags'), dense: true),
                ref.watch(lookupProvider).maybeWhen(
                  data: (lkp) => _buildMultiSelectSection('tags', lkp.tags, l),
                  orElse: () => const SizedBox.shrink(),
                ),
                const Divider(height: 1),

                // Correspondents
                ListTile(title: Text('Correspondents'), dense: true),
                ref.watch(lookupProvider).maybeWhen(
                  data: (lkp) => _buildMultiSelectSection('correspondents', lkp.correspondents, l),
                  orElse: () => const SizedBox.shrink(),
                ),
                const Divider(height: 1),

                // Document types
                ListTile(title: Text('Document Types'), dense: true),
                ref.watch(lookupProvider).maybeWhen(
                  data: (lkp) => _buildMultiSelectSection('types', lkp.documentTypes, l),
                  orElse: () => const SizedBox.shrink(),
                ),
                const Divider(height: 1),

                // Storage paths
                ListTile(title: Text('Storage Paths'), dense: true),
                ref.watch(lookupProvider).maybeWhen(
                  data: (lkp) => _buildMultiSelectSection('paths', lkp.storagePaths, l),
                  orElse: () => const SizedBox.shrink(),
                ),
                const Divider(height: 1),

                // ASN
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextFormField(
                    initialValue: _asnText,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'ASN',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onChanged: (v) => setState(() => _asnText = v),
                  ),
                ),

                const SizedBox(height: 8),

                // Untagged checkbox
                CheckboxListTile(
                  title: Text(l.docsUntagged),
                  value: _withoutTags,
                  onChanged: (v) => setState(() => _withoutTags = v!),
                ),

                // Date ranges
                ExpansionTile(
                  title: const Text('Date ranges'),
                  children: [
                    ListTile(
                      title: const Text('Created from'),
                      trailing: Text(_ymd(_createdFrom)),
                      onTap: () => _pickDate(true, (d) => setState(() => _createdFrom = d)),
                    ),
                    ListTile(
                      title: const Text('Created to'),
                      trailing: Text(_ymd(_createdTo)),
                      onTap: () => _pickDate(false, (d) => setState(() => _createdTo = d)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMultiSelectSection(String kind, Map<int, Label> items, AppLocalizations l) {
    final filtered = items.values.where((i) {
      if (_searchFilter.isEmpty) return true;
      return i.name.toLowerCase().contains(_searchFilter.toLowerCase());
    }).toList()..sort((a, b) => a.name.compareTo(b.name));

    Set<int> selection;
    switch (kind) {
      case 'tags':
        selection = _tagIds;
        break;
      case 'correspondents':
        selection = _correspondentIds;
        break;
      case 'types':
        selection = _typeIds;
        break;
      default:
        selection = _pathIds;
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 150),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          children: filtered.map((item) {
            final isSelected = selection.contains(item.id);
            return FilterChip(
              label: Text(item.name),
              selected: isSelected,
              onSelected: (sel) {
                final set = switch (kind) {
                  'tags' => _tagIds,
                  'correspondents' => _correspondentIds,
                  'types' => _typeIds,
                  _ => _pathIds,
                };
                if (sel) set.add(item.id); else set.remove(item.id);
                setState(() {});
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  String _ymd(DateTime? d) => d == null ? '–' : '${d.day}.${d.month}.${d.year}';

  Future<void> _pickDate(bool from, void Function(DateTime) setter) async {
    final initial = from ? _createdFrom ?? _createdTo ?? DateTime.now() : _createdTo ?? _createdFrom ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setter(picked);
  }
}
