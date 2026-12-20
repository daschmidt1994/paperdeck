import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/widgets/common.dart';

extension LabelDisplay on LabelKind {
  String title(BuildContext context) => switch (this) {
    LabelKind.tag => context.l10n.docsTags,
    LabelKind.correspondent => context.l10n.docsCorrespondent,
    LabelKind.documentType => context.l10n.docsType,
    LabelKind.storagePath => context.l10n.docsStoragePath,
  };
  String get field => switch (this) {
    LabelKind.tag => 'tags',
    LabelKind.correspondent => 'correspondent',
    LabelKind.documentType => 'document_type',
    LabelKind.storagePath => 'storage_path',
  };
}

Future<DateTime?> pickDate(BuildContext context, DateTime? value) => showDatePicker(
  context: context,
  initialDate: value ?? DateTime.now(),
  firstDate: DateTime(1),
  lastDate: DateTime(9999, 12, 31),
);

Future<T?> documentSheet<T>(BuildContext context, Widget child) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (ctx) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
    child: SafeArea(top: false, child: FractionallySizedBox(heightFactor: .9, child: child)),
  ),
);

/// Cancellation returns null. An empty set explicitly clears the selection.
Future<Set<int>?> pickItems(
  BuildContext context,
  String title,
  Map<int, String> items, {
  Set<int> initial = const {},
  bool multi = false,
  bool clearable = false,
}) {
  final selection = {...initial};
  String search = '';
  return documentSheet(
    context,
    StatefulBuilder(
      builder: (ctx, update) {
        final l = ctx.l10n;
        final ids = items.keys.where((id) => items[id]!.toLowerCase().contains(search)).toList();
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(child: Text(title, style: ctx.text.titleLarge)),
                  if (multi) FilledButton(onPressed: () => Navigator.pop(ctx, selection), child: Text(l.actionApply)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l.actionSearch),
                onChanged: (v) => update(() => search = v.trim().toLowerCase()),
              ),
            ),
            if (clearable)
              ListTile(
                leading: const Icon(Icons.block),
                title: Text(l.docsNone),
                onTap: () => Navigator.pop(ctx, <int>{}),
              ),
            if (ids.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(l.noResults)),
            Expanded(
              child: ListView.builder(
                itemCount: ids.length,
                itemBuilder: (_, i) {
                  final id = ids[i];
                  final name = Text(items[id]!);
                  return multi
                      ? CheckboxListTile(
                          value: selection.contains(id),
                          title: name,
                          onChanged: (v) => update(() {
                            if (v == true) {
                              selection.add(id);
                            } else {
                              selection.remove(id);
                            }
                          }),
                        )
                      : ListTile(title: name, selected: selection.contains(id), onTap: () => Navigator.pop(ctx, {id}));
                },
              ),
            ),
          ],
        );
      },
    ),
  );
}

Map<int, String> labelNames(Map<int, Label> labels) => labels.map((id, item) => MapEntry(id, item.name));
String selectedNames(Map<int, Label> labels, Set<int> ids, String empty) =>
    ids.isEmpty ? empty : ids.map((id) => labels[id]?.name ?? '#$id').join(', ');
