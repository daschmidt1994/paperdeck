import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/data/document_filter.dart';
import '../../core/data/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'custom_field_form.dart';
import 'label_form.dart';
import 'labels_providers.dart';

/// Labels tab (tab 3): segmented selector for Tags | Korrespondenten | Dokumenttypen | Speicherpfade | Felder.
class LabelsScreen extends ConsumerStatefulWidget {
  const LabelsScreen({super.key});

  @override
  ConsumerState<LabelsScreen> createState() => _LabelsScreenState();
}

class _LabelsScreenState extends ConsumerState<LabelsScreen> {
  LabelKind? _selectedKind = LabelKind.tag; // null = custom fields
  LabelSort _sort = LabelSort.documentCountDesc;
  String _search = '';
  bool _loading = false;

  static const _tabIcons = <LabelKind, IconData>{
    LabelKind.tag: Icons.tag_outlined,
    LabelKind.correspondent: Icons.person_outline,
    LabelKind.documentType: Icons.category_outlined,
    LabelKind.storagePath: Icons.folder_outlined,
  };

  static const _tabLabels = <LabelKind, String>{
    LabelKind.tag: 'labelsTabsTags',
    LabelKind.correspondent: 'labelsTabsCorrespondents',
    LabelKind.documentType: 'labelsTabsDocumentTypes',
    LabelKind.storagePath: 'labelsTabsStoragePaths',
  };

  static const List<LabelKind> _kinds = [
    LabelKind.tag,
    LabelKind.correspondent,
    LabelKind.documentType,
    LabelKind.storagePath,
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    invalidateMetadata(ref.invalidate);
    await Future.delayed(const Duration(milliseconds: 50));
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lookup = ref.watch(lookupProvider);
    final stats = ref.watch(statisticsProvider);
    final kind = _selectedKind;

    final labels = switch (lookup) {
      AsyncData(:final value) => _filteredAndSorted(value, kind),
      _ => const [],
    };
    final count = labels.length;
    final kindLabel = kind == null ? 'labelsTabsCustomFields' : l10nKey(kind);

    return RefreshIndicator(
      onRefresh: _load,
      child: Column(
        children: [
          // Header with count badge
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Icon(kind == null ? Icons.text_fields : _tabIcons[kind!], size: 20, color: context.colors.primary),
                const SizedBox(width: 8),
                Text(
                  l[kindLabel],
                  style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 8),
                CountBadge(count),
                const Spacer(),
                if (kind != null)
                  IconButton(
                    tooltip: l.labelsCreate,
                    icon: const Icon(Icons.add),
                    onPressed: () => _showCreateDialog(context),
                  ),
                if (kind == null)
                  IconButton(
                    tooltip: l.labelsCreate,
                    icon: const Icon(Icons.add),
                    onPressed: () => _showCreateCustomField(context),
                  ),
              ],
            ),
          ),
          // Segmented selector
          _SegmentedSelector(
            selected: kind,
            onChanged: (k) {
              setState(() {
                _selectedKind = k;
                _search = '';
              });
            },
          ),
          // Search + sort
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: l.labelsSearch,
                      prefixIcon: const Icon(Icons.search, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(28)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    onChanged: (v) => setState(() => _search = v),
                  ),
                ),
                const SizedBox(width: 8),
                if (kind != null)
                  PopupMenuButton<LabelSort>(
                    tooltip: 'Sort',
                    icon: const Icon(Icons.sort, size: 20),
                    itemBuilder: (ctx) => [
                      PopupMenuItem(value: LabelSort.nameAsc, child: Text('Name A–Z')),
                      PopupMenuItem(value: LabelSort.nameDesc, child: Text('Name Z–A')),
                      PopupMenuItem(value: LabelSort.documentCountDesc, child: Text('Documents ↓')),
                      PopupMenuItem(value: LabelSort.documentCountAsc, child: Text('Documents ↑')),
                    ],
                    onSelected: (s) => setState(() => _sort = s),
                  ),
              ],
            ),
          ),
          // Content
          Expanded(
            child: switch (lookup) {
              AsyncData(:final value) => _buildList(context, value, kind, labels),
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

  Widget _buildList(BuildContext context, Lookup lookup, LabelKind? kind, List<dynamic> labels) {
    if (kind == null) {
      // Custom fields view
      return _buildCustomFieldsList(context, lookup.customFields.values.where((f) => f.name.toLowerCase().contains(_search.toLowerCase())).toList());
    }
    if (labels.isEmpty) {
      return EmptyState(
        icon: _tabIcons[kind!],
        title: l10nKey(kind!),
        message: context.l10n.noResults,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: labels.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) => _LabelRow(
        label: labels[index] as Label,
        kind: kind!,
        lookup: lookup,
        onFilter: () => _applyFilter(context, labels[index] as Label),
        onEdit: () => _showEditDialog(context, labels[index] as Label),
        onDelete: () => _showDeleteConfirm(context, labels[index] as Label),
      ),
    );
  }

  List<dynamic> _filteredAndSorted(Lookup lookup, LabelKind? kind) {
    if (kind == null) return const [];
    final all = lookup.of(kind);
    var list = all.values.where((l) => l.name.toLowerCase().contains(_search.toLowerCase())).toList();
    return sortLabels(list, _sort);
  }

  Widget _buildCustomFieldsList(BuildContext context, List<CustomField> fields) {
    if (fields.isEmpty) {
      return EmptyState(
        icon: Icons.text_fields,
        title: 'labelsTabsCustomFields',
        message: context.l10n.noResults,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: fields.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final field = fields[index];
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: _dataTypeIcon(field.dataType),
          title: Text(field.name, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
          subtitle: Text(
            '${_dataTypeLabel(context.l10n, field.dataType)} · ${field.documentCount} documents',
            style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'labelsEdit',
                icon: const Icon(Icons.edit_outlined, size: 20),
                onPressed: () => _showEditCustomField(context, field),
              ),
              IconButton(
                tooltip: 'labelsDelete',
                icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                onPressed: () => _showDeleteCustomFieldConfirm(context, field),
              ),
            ],
          ),
        );
      },
    );
  }

  IconData _dataTypeIcon(CustomFieldType type) {
    return switch (type) {
      CustomFieldType.string => Icons.text_fields,
      CustomFieldType.url => Icons.link,
      CustomFieldType.date => Icons.calendar_today,
      CustomFieldType.boolean => Icons.check_box,
      CustomFieldType.integer => Icons.numbers,
      CustomFieldType.float => Icons.calculate,
      CustomFieldType.monetary => Icons.attach_money,
      CustomFieldType.documentlink => Icons.link_off,
      CustomFieldType.select => Icons.list,
      CustomFieldType.longtext => Icons.description,
    };
  }

  String _dataTypeLabel(AppLocalizations l, CustomFieldType type) {
    return switch (type) {
      CustomFieldType.string => l.labelsCustomFieldString,
      CustomFieldType.url => l.labelsCustomFieldUrl,
      CustomFieldType.date => l.labelsCustomFieldDate,
      CustomFieldType.boolean => l.labelsCustomFieldBoolean,
      CustomFieldType.integer => l.labelsCustomFieldInteger,
      CustomFieldType.float => l.labelsCustomFieldFloat,
      CustomFieldType.monetary => l.labelsCustomFieldMonetary,
      CustomFieldType.documentlink => l.labelsCustomFieldDocumentLink,
      CustomFieldType.select => l.labelsCustomFieldSelect,
      CustomFieldType.longtext => l.labelsCustomFieldLongText,
    };
  }

  void _applyFilter(BuildContext context, Label label) {
    ref.read(documentQueryProvider.notifier).set(
      DocumentQuery(tagIds: {label.id}),
    );
    StatefulNavigationShell.maybeOf(context)?.goBranch(1);
  }

  void _showCreateDialog(BuildContext context) {
    final form = LabelFormData(kind: _selectedKind);
    showDialog(
      context: context,
      builder: (ctx) => LabelFormDialog(
        form: form,
        kind: _selectedKind!,
        lookup: ref.read(lookupProvider.valueOrNull ?? const Lookup()),
        onSubmit: (data) async {
          final label = data.toLabel(_selectedKind!);
          if (label == null) return;
          final client = ref.read(clientProvider);
          try {
            await client.createLabel(label);
            invalidateMetadata(ref.invalidate);
            Navigator.pop(ctx);
            if (mounted) _load();
          } catch (e) {
            showErrorSnack(context, e);
          }
        },
      ),
    );
  }

  void _showEditDialog(BuildContext context, Label label) {
    final form = LabelFormData(
      kind: label.kind,
      name: label.name,
      match: label.match,
      matchingAlgorithm: label.matchingAlgorithm,
      isInsensitive: label.isInsensitive,
      color: label.color ?? '#a6cee3',
      isInboxTag: label.isInboxTag,
      parent: label.parent,
      path: label.path ?? '',
    );
    showDialog(
      context: context,
      builder: (ctx) => LabelFormDialog(
        form: form,
        kind: label.kind,
        lookup: ref.read(lookupProvider.valueOrNull ?? const Lookup()),
        onSubmit: (data) async {
          final label = data.toLabel(label.kind);
          if (label == null) return;
          final client = ref.read(clientProvider);
          try {
            final updated = await client.updateLabel(label.copyWith(id: label.id));
            invalidateMetadata(ref.invalidate);
            Navigator.pop(ctx);
            if (mounted) _load();
          } catch (e) {
            showErrorSnack(context, e);
          }
        },
      ),
    );
  }

  Future<void> _showDeleteConfirm(BuildContext context, Label label) async {
    final l = context.l10n;
    final confirmed = await confirmDialog(
      context,
      title: l.labelsDelete,
      message: l.labelsDeleteConfirm(name: label.name, count: label.documentCount),
      confirmLabel: l.actionDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final client = ref.read(clientProvider);
    try {
      await client.deleteLabel(label.kind, label.id);
      invalidateMetadata(ref.invalidate);
      if (mounted) _load();
    } catch (e) {
      showErrorSnack(context, e);
    }
  }

  void _showCreateCustomField(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => CustomFieldFormDialog(
        field: null,
        onSubmit: (field) async {
          final client = ref.read(clientProvider);
          try {
            final created = await client.createCustomField(field.name, field.dataType, extraData: field.extraData);
            invalidateMetadata(ref.invalidate);
            Navigator.pop(ctx);
            if (mounted) _load();
          } catch (e) {
            showErrorSnack(context, e);
          }
        },
      ),
    );
  }

  void _showEditCustomField(BuildContext context, CustomField field) {
    showDialog(
      context: context,
      builder: (ctx) => CustomFieldFormDialog(
        field: field,
        onSubmit: (updated) async {
          final client = ref.read(clientProvider);
          try {
            final extraData = <String, dynamic>{};
            if (updated.dataType == CustomFieldType.select) {
              extraData['select_options'] = updated.extraData['select_options'] ?? [];
            } else if (updated.dataType == CustomFieldType.monetary) {
              extraData['default_currency'] = updated.extraData['default_currency'] ?? 'EUR';
            }
            final result = await client.updateCustomField(updated.id, name: updated.name, extraData: extraData);
            invalidateMetadata(ref.invalidate);
            Navigator.pop(ctx);
            if (mounted) _load();
          } catch (e) {
            showErrorSnack(context, e);
          }
        },
      ),
    );
  }

  Future<void> _showDeleteCustomFieldConfirm(BuildContext context, CustomField field) async {
    final l = context.l10n;
    final confirmed = await confirmDialog(
      context,
      title: l.labelsDelete,
      message: l.labelsCustomFieldDeleteConfirm(name: field.name),
      confirmLabel: l.actionDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final client = ref.read(clientProvider);
    try {
      await client.deleteCustomField(field.id);
      invalidateMetadata(ref.invalidate);
      if (mounted) _load();
    } catch (e) {
      showErrorSnack(context, e);
    }
  }
}

/// Segmented selector for label kinds.
class _SegmentedSelector extends StatelessWidget {
  const _SegmentedSelector({required this.selected, required this.onChanged});

  final LabelKind? selected;
  final ValueChanged<LabelKind?> onChanged;

  static const _kinds = <LabelKind>[
    LabelKind.tag,
    LabelKind.correspondent,
    LabelKind.documentType,
    LabelKind.storagePath,
  ];

  static const _icons = <LabelKind, IconData>{
    LabelKind.tag: Icons.tag_outlined,
    LabelKind.correspondent: Icons.person_outline,
    LabelKind.documentType: Icons.category_outlined,
    LabelKind.storagePath: Icons.folder_outlined,
  };

  static const _labels = <LabelKind, String>{
    LabelKind.tag: 'labelsTabsTags',
    LabelKind.correspondent: 'labelsTabsCorrespondents',
    LabelKind.documentType: 'labelsTabsDocumentTypes',
    LabelKind.storagePath: 'labelsTabsStoragePaths',
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          // Custom fields tab
          Expanded(
            child: ChoiceChip(
              label: Text(l.labelsTabsCustomFields),
              icon: const Icon(Icons.text_fields, size: 18),
              selected: selected == null,
              onSelected: (_) => onChanged(null),
              side: BorderSide(color: context.colors.outlineVariant),
            ),
          ),
          for (final kind in _kinds)
            Expanded(
              child: ChoiceChip(
                label: Text(l[l10nKey(kind)]),
                icon: Icon(_icons[kind], size: 18),
                selected: kind == selected,
                onSelected: (_) => onChanged(kind),
                side: BorderSide(color: context.colors.outlineVariant),
              ),
            ),
        ],
      ),
    );
  }
}

/// Single label row.
class _LabelRow extends StatelessWidget {
  const _LabelRow({
    required this.label,
    required this.kind,
    required this.lookup,
    required this.onFilter,
    required this.onEdit,
    required this.onDelete,
  });

  final Label label;
  final LabelKind kind;
  final Lookup lookup;
  final VoidCallback onFilter;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final canEdit = label.userCanChange;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: _buildLeading(),
      title: Text(
        label.name,
        style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w500),
      ),
      subtitle: Row(
        children: [
          Text(
            l.labelsDocumentCount(count: label.documentCount),
            style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
          ),
          if (kind == LabelKind.tag && label.isInboxTag) ...[
            const SizedBox(width: 8),
            const Icon(Icons.inbox_outlined, size: 14, color: Colors.blue),
            Text('Inbox', style: context.text.labelSmall?.copyWith(color: Colors.blue)),
          ],
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: l.labelsFilter,
            icon: const Icon(Icons.filter_list_outlined, size: 20),
            onPressed: onFilter,
          ),
          if (canEdit) ...[
            IconButton(
              tooltip: l.labelsEdit,
              icon: const Icon(Icons.edit_outlined, size: 20),
              onPressed: onEdit,
            ),
            IconButton(
              tooltip: l.labelsDelete,
              icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
              onPressed: onDelete,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLeading() {
    switch (kind) {
      case LabelKind.tag:
        return Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: parseHexColor(label.color, Colors.grey),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.tag,
            size: 16,
            color: parseHexColor(label.textColor, Colors.white),
          ),
        );
      case LabelKind.correspondent:
        return const Icon(Icons.person_outline, size: 32, color: Colors.grey);
      case LabelKind.documentType:
        return const Icon(Icons.category_outlined, size: 32, color: Colors.grey);
      case LabelKind.storagePath:
        return const Icon(Icons.folder_outlined, size: 32, color: Colors.grey);
    }
  }
}

/// Returns the l10n key for a label kind.
String l10nKey(LabelKind kind) => switch (kind) {
  LabelKind.tag => 'labelsTabsTags',
  LabelKind.correspondent => 'labelsTabsCorrespondents',
  LabelKind.documentType => 'labelsTabsDocumentTypes',
  LabelKind.storagePath => 'labelsTabsStoragePaths',
};
