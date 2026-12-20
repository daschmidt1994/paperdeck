import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/data/document_filter.dart';
import '../../core/data/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'custom_field_form.dart';
import 'label_form.dart';
import 'labels_providers.dart';

class LabelsScreen extends ConsumerStatefulWidget {
  const LabelsScreen({super.key});

  @override
  ConsumerState<LabelsScreen> createState() => _LabelsScreenState();
}

class _Entry {
  _Entry.label(Label item) : label = item, field = null;
  _Entry.field(CustomField item) : field = item, label = null;

  final Label? label;
  final CustomField? field;
  String get name => label?.name ?? field!.name;
  int get count => label?.documentCount ?? field!.documentCount;
  int get id => label?.id ?? field!.id;
}

enum _Sort { name, count }

class _LabelsScreenState extends ConsumerState<LabelsScreen> {
  final _search = TextEditingController();
  LabelKind? _kind = LabelKind.tag;
  _Sort _sort = _Sort.count;
  bool _descending = true;
  bool _deleting = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final kind = _kind;
    try {
      if (kind == null) {
        ref.invalidate(customFieldsProvider);
        await ref.read(customFieldsProvider.future);
      } else {
        ref.invalidate(labelsProvider(kind));
        await ref.read(labelsProvider(kind).future);
      }
    } catch (_) {
      // The list shows the provider error and a retry button.
    }
  }

  void _filter(_Entry item) {
    final current = ref.read(documentQueryProvider);
    final base = DocumentQuery(sortField: current.sortField, sortReverse: current.sortReverse);
    final query = switch (item.label?.kind) {
      LabelKind.tag => base.copyWith(tagIds: {item.id}),
      LabelKind.correspondent => base.copyWith(correspondentIds: {item.id}),
      LabelKind.documentType => base.copyWith(documentTypeIds: {item.id}),
      LabelKind.storagePath => base.copyWith(storagePathIds: {item.id}),
      null => base.copyWith(customFieldQuery: jsonEncode([item.id, 'exists', true])),
    };
    ref.read(documentQueryProvider.notifier).set(query);
    StatefulNavigationShell.maybeOf(context)?.goBranch(1);
  }

  void _edit([_Entry? item]) {
    final kind = _kind;
    final editor = kind == null
        ? CustomFieldForm(field: item?.field)
        : LabelForm(
            kind: kind,
            label: item?.label,
            tags: kind == LabelKind.tag ? ref.read(labelsProvider(kind)).value?.data ?? [] : [],
          );
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => editor));
  }

  Future<void> _delete(_Entry item) async {
    final kind = item.label?.kind;
    final client = ref.read(clientProvider);
    final l = context.l10n;
    final confirmed = await confirmDialog(
      context,
      title: l.actionDelete,
      message: kind == null
          ? l.labelsCustomFieldDeleteConfirm(item.name, item.count)
          : l.labelsDeleteConfirm(item.name, item.count),
      confirmLabel: l.actionDelete,
      destructive: true,
    );
    if (!confirmed || !mounted || client != ref.read(clientProvider)) return;
    setState(() => _deleting = true);
    try {
      if (kind == null) {
        await client.deleteCustomField(item.id);
      } else {
        await client.deleteLabel(kind, item.id);
      }
      if (mounted) invalidateLabels(ref, kind);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  int _compare(_Entry a, _Entry b) {
    final names = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    final order = _sort == _Sort.name ? names : a.count.compareTo(b.count);
    if (order == 0) return names;
    return _descending ? -order : order;
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    final l = context.l10n;
    final tabs = {
      LabelKind.tag: (l.labelsTabsTags, Icons.label_outline),
      LabelKind.correspondent: (l.labelsTabsCorrespondents, Icons.person_outline),
      LabelKind.documentType: (l.labelsTabsDocumentTypes, Icons.description_outlined),
      LabelKind.storagePath: (l.labelsTabsStoragePaths, Icons.folder_outlined),
      null: (l.labelsTabsCustomFields, Icons.tune),
    };
    final (title, icon) = tabs[kind]!;
    final AsyncValue<Cached<List<Object>>> state = kind == null
        ? ref.watch(customFieldsProvider)
        : ref.watch(labelsProvider(kind));
    // A failed refresh or an account switch may retain a previous value.
    final value = state.asData?.value;
    final canWrite = value != null && !value.fromCache && !_deleting && !state.isLoading;
    final search = _search.text.trim().toLowerCase();
    final entries = [
      for (final item in value?.data ?? const [])
        if (item is Label && item.name.toLowerCase().contains(search))
          _Entry.label(item)
        else if (item is CustomField && item.name.toLowerCase().contains(search))
          _Entry.field(item),
    ]..sort(_compare);

    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (value?.fromCache == true) SliverToBoxAdapter(child: OfflineBanner(updatedAt: value?.updatedAt)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Icon(icon, size: 20, color: context.colors.primary),
                            const SizedBox(width: 8),
                            Flexible(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 170),
                                child: Text(
                                  title,
                                  key: ValueKey(title),
                                  style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (value != null) CountBadge(entries.length),
                          ],
                        ),
                      ),
                      PopupMenuButton<_Sort>(
                        tooltip: l.labelsSort,
                        icon: Icon(_descending ? Icons.sort : Icons.sort_by_alpha),
                        onSelected: (order) => setState(() {
                          _descending = _sort == order ? !_descending : order == _Sort.count;
                          _sort = order;
                        }),
                        itemBuilder: (_) => [
                          for (final order in _Sort.values)
                            PopupMenuItem(
                              value: order,
                              child: Row(
                                children: [
                                  Expanded(child: Text(order == _Sort.name ? l.labelsName : l.labelsCount)),
                                  if (_sort == order) Icon(_descending ? Icons.arrow_downward : Icons.arrow_upward),
                                ],
                              ),
                            ),
                        ],
                      ),
                      IconButton(
                        tooltip: l.actionCreate,
                        onPressed: canWrite ? () => _edit() : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  SegmentedButton<LabelKind?>(
                    showSelectedIcon: false,
                    segments: [
                      for (final entry in tabs.entries)
                        ButtonSegment(value: entry.key, icon: Icon(entry.value.$2), tooltip: entry.value.$1),
                    ],
                    selected: {kind},
                    onSelectionChanged: (selected) => setState(() {
                      _kind = selected.single;
                      _search.clear();
                    }),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: l.labelsSearch,
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l.actionReset,
                              onPressed: () => setState(_search.clear),
                              icon: const Icon(Icons.clear),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: Divider()),
          if (_deleting || state.isRefreshing) const SliverToBoxAdapter(child: LinearProgressIndicator()),
          if (state.hasError)
            SliverFillRemaining(
              hasScrollBody: false,
              child: ErrorView(error: state.error!, onRetry: _refresh),
            )
          else if (value == null)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
          else if (entries.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(icon: icon, title: search.isEmpty ? l.emptyTitle : l.noResults),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
              sliver: SliverList.separated(
                itemCount: entries.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, index) => _row(entries[index], icon, canWrite),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(_Entry item, IconData icon, bool canWrite) {
    final l = context.l10n;
    final label = item.label;
    final field = item.field?.dataType.display(l);
    final bg = parseHexColor(label?.color, context.colors.primaryContainer);
    final fg = parseHexColor(
      label?.textColor,
      ThemeData.estimateBrightnessForColor(bg) == Brightness.dark ? Colors.white : Colors.black,
    );
    final count = l.labelsDocumentCount(item.count);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            if (label?.kind == LabelKind.tag)
              CircleAvatar(backgroundColor: bg, foregroundColor: fg, child: const Icon(Icons.label))
            else
              IconTile(icon: field?.$2 ?? icon, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(item.name, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                      ),
                      if (label?.isInboxTag == true)
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Tooltip(
                            message: l.labelsInboxTag,
                            child: Icon(Icons.inbox_outlined, size: 18, color: context.colors.primary),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    field == null ? count : '${field.$1} · $count',
                    style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            IconButton(tooltip: l.actionFilter, icon: const Icon(Icons.filter_list), onPressed: () => _filter(item)),
            if (label?.userCanChange ?? true) ...[
              IconButton(
                tooltip: l.actionEdit,
                icon: const Icon(Icons.edit),
                onPressed: canWrite ? () => _edit(item) : null,
              ),
              IconButton(
                tooltip: l.actionDelete,
                icon: const Icon(Icons.delete),
                color: context.colors.error,
                onPressed: canWrite ? () => _delete(item) : null,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
