import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/data/document_filter.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import 'pickers.dart';
import 'custom_field_utils.dart';

class FilterBottomSheet extends ConsumerStatefulWidget {
  const FilterBottomSheet({super.key});
  @override
  ConsumerState<FilterBottomSheet> createState() => _FilterBottomSheetState();
}

class _FilterBottomSheetState extends ConsumerState<FilterBottomSheet> {
  late DocumentQuery q = ref.read(documentQueryProvider);
  late final asn = TextEditingController(text: q.asn?.toString());
  @override
  void dispose() {
    asn.dispose();
    super.dispose();
  }

  void update(DocumentQuery value) => setState(() => q = value);

  Widget dates(String label, DateTime? value, ValueChanged<DateTime?> change) => ListTile(
    title: Text(label),
    subtitle: Text(value == null ? context.l10n.docsAny : formatDate(context, value)),
    trailing: value == null
        ? const Icon(Icons.date_range)
        : IconButton(tooltip: context.l10n.docsClear, onPressed: () => change(null), icon: const Icon(Icons.clear)),
    onTap: () async {
      final result = await pickDate(context, value);
      if (mounted && result != null) change(result);
    },
  );

  Widget labels(
    Lookup lookup,
    LabelKind kind,
    Set<int> ids,
    ValueChanged<Set<int>> change, {
    String? title,
    bool? none,
    ValueChanged<bool>? onNone,
  }) {
    final name = title ?? kind.title(context);
    final values = lookup.of(kind);
    return ListTile(
      title: Text(name),
      subtitle: Text(
        none == true ? context.l10n.docsNone : selectedNames(values, ids, context.l10n.docsAny),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: none == null
          ? const Icon(Icons.chevron_right)
          : FilterChip(label: Text(context.l10n.docsNone), selected: none, onSelected: onNone),
      onTap: () async {
        final result = await pickItems(context, name, labelNames(values), initial: ids, multi: true);
        if (mounted && result != null) change(result);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final valid = validAsn(asn.text);
    bool reversed(DateTime? start, DateTime? end) => start != null && end != null && start.isAfter(end);
    final rangeError = reversed(q.createdFrom, q.createdTo) || reversed(q.addedFrom, q.addedTo);
    return Column(
      children: [
        Row(
          children: [
            TextButton(
              onPressed: () {
                ref.read(documentQueryProvider.notifier).reset();
                Navigator.pop(context);
              },
              child: Text(l.actionReset),
            ),
            Expanded(
              child: Center(child: Text(l.actionFilter, style: context.text.titleLarge)),
            ),
            FilledButton(
              onPressed: !valid || rangeError
                  ? null
                  : () {
                      ref
                          .read(documentQueryProvider.notifier)
                          .set(q.copyWith(asn: int.tryParse(asn.text.trim(), radix: 10)));
                      Navigator.pop(context);
                    },
              child: Text(l.actionApply),
            ),
            const SizedBox(width: 12),
          ],
        ),
        if (rangeError) Text(l.docsRangeInvalid, style: TextStyle(color: context.colors.error)),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              AsyncView(
                value: ref.watch(lookupProvider),
                onRetry: () => invalidateMetadata(ref.invalidate),
                data: (lookup) => Column(
                  children: [
                    labels(
                      lookup,
                      LabelKind.tag,
                      q.tagIds,
                      (ids) => update(
                        q.copyWith(tagIds: ids, excludedTagIds: q.excludedTagIds.difference(ids), withoutTags: false),
                      ),
                    ),
                    SegmentedButton<TagMatch>(
                      segments: [
                        ButtonSegment(value: TagMatch.all, label: Text(l.docsAll)),
                        ButtonSegment(value: TagMatch.any, label: Text(l.docsAnyTag)),
                      ],
                      selected: {q.tagMatch},
                      onSelectionChanged: (v) => update(q.copyWith(tagMatch: v.first)),
                    ),
                    labels(
                      lookup,
                      LabelKind.tag,
                      q.excludedTagIds,
                      (ids) =>
                          update(q.copyWith(excludedTagIds: ids, tagIds: q.tagIds.difference(ids), withoutTags: false)),
                      title: l.docsExclude,
                    ),
                    SwitchListTile(
                      title: Text(l.docsUntagged),
                      value: q.withoutTags,
                      onChanged: (v) => update(q.copyWith(withoutTags: v, tagIds: {}, excludedTagIds: {})),
                    ),
                    const Divider(),
                    labels(
                      lookup,
                      LabelKind.correspondent,
                      q.correspondentIds,
                      (ids) => update(q.copyWith(correspondentIds: ids, withoutCorrespondent: false)),
                      none: q.withoutCorrespondent,
                      onNone: (v) => update(q.copyWith(correspondentIds: {}, withoutCorrespondent: v)),
                    ),
                    labels(
                      lookup,
                      LabelKind.documentType,
                      q.documentTypeIds,
                      (ids) => update(q.copyWith(documentTypeIds: ids, withoutDocumentType: false)),
                      none: q.withoutDocumentType,
                      onNone: (v) => update(q.copyWith(documentTypeIds: {}, withoutDocumentType: v)),
                    ),
                    labels(
                      lookup,
                      LabelKind.storagePath,
                      q.storagePathIds,
                      (ids) => update(q.copyWith(storagePathIds: ids)),
                    ),
                  ],
                ),
              ),
              SectionHeader(l.docsInbox),
              SegmentedButton<int>(
                segments: [
                  ButtonSegment(value: 0, label: Text(l.docsAny)),
                  ButtonSegment(value: 1, label: Text(l.docsYes)),
                  ButtonSegment(value: 2, label: Text(l.docsNo)),
                ],
                selected: {
                  q.inInbox == null
                      ? 0
                      : q.inInbox!
                      ? 1
                      : 2,
                },
                onSelectionChanged: (s) => update(q.copyWith(inInbox: s.first == 0 ? null : s.first == 1)),
              ),
              dates(l.docsCreatedFrom, q.createdFrom, (d) => update(q.copyWith(createdFrom: d))),
              dates(l.docsCreatedTo, q.createdTo, (d) => update(q.copyWith(createdTo: d))),
              dates(l.docsAddedFrom, q.addedFrom, (d) => update(q.copyWith(addedFrom: d))),
              dates(l.docsAddedTo, q.addedTo, (d) => update(q.copyWith(addedTo: d))),
              TextField(
                controller: asn,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: l.docsAsn, errorText: valid ? null : l.docsAsnInvalid),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
