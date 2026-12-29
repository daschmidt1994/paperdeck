import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import 'pickers.dart';

/// Opens the quick editor for tags, correspondent and document type.
/// Every tap is saved immediately; the result is the last saved document (null if nothing changed).
Future<Document?> showQuickEdit(BuildContext context, Document document) async {
  Document? latest;
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: QuickEditSheet(document: document, onSaved: (d) => latest = d),
    ),
  );
  return latest;
}

class QuickEditSheet extends ConsumerStatefulWidget {
  const QuickEditSheet({super.key, required this.document, required this.onSaved});
  final Document document;
  final ValueChanged<Document> onSaved;

  @override
  ConsumerState<QuickEditSheet> createState() => _QuickEditSheetState();
}

class _QuickEditSheetState extends ConsumerState<QuickEditSheet> {
  static const _collapsed = {LabelKind.tag: 30, LabelKind.correspondent: 10, LabelKind.documentType: 10};

  late Document doc = widget.document;

  /// Last state the server confirmed; restored when a write fails.
  late Document confirmed = widget.document;
  Future<void> queue = Future.value();
  int pending = 0;
  bool creating = false;
  String search = '';
  final expanded = <LabelKind>{};
  final searchField = TextEditingController();

  @override
  void dispose() {
    searchField.dispose();
    super.dispose();
  }

  Document with_(Map<String, dynamic> changes) => Document.fromJson({...doc.toJson(), ...changes});

  /// Writes are serialized so that quick successive taps reach the server in tap order.
  void save(Map<String, dynamic> changes) {
    final client = ref.read(clientProvider);
    setState(() {
      doc = with_(changes);
      pending++;
    });
    queue = queue.then((_) async {
      try {
        final updated = await client.updateDocument(doc.id, changes);
        confirmed = updated;
        widget.onSaved(updated);
      } catch (e) {
        if (!mounted) return;
        setState(() => doc = confirmed);
        showErrorSnack(context, e);
      } finally {
        if (mounted) setState(() => pending--);
      }
    });
  }

  void toggleTag(int id) {
    final tags = [...doc.tags];
    tags.contains(id) ? tags.remove(id) : tags.add(id);
    save({'tags': tags});
  }

  void choose(LabelKind kind, int id) {
    final current = kind == LabelKind.correspondent ? doc.correspondent : doc.documentType;
    save({kind.field: current == id ? null : id});
  }

  Future<void> createTag(String name) async {
    setState(() => creating = true);
    try {
      final tag = await ref.read(clientProvider).createLabel(Label(kind: LabelKind.tag, id: 0, name: name));
      ref.invalidate(labelsProvider(LabelKind.tag));
      if (!mounted) return;
      searchField.clear();
      setState(() => search = '');
      save({
        'tags': [...doc.tags, tag.id],
      });
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => creating = false);
    }
  }

  List<Label> visible(LabelKind kind, Map<int, Label> all, Set<int> selected) {
    final q = search.toLowerCase();
    final items = all.values.where((l) => q.isEmpty || l.name.toLowerCase().contains(q)).toList()
      ..sort((a, b) {
        final s = (selected.contains(b.id) ? 1 : 0) - (selected.contains(a.id) ? 1 : 0);
        if (s != 0) return s;
        final c = b.documentCount - a.documentCount;
        return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final limit = _collapsed[kind]!;
    if (q.isNotEmpty || expanded.contains(kind) || items.length <= limit + 2) return items;
    return items.take(limit).toList();
  }

  Widget section(LabelKind kind, Map<int, Label> all, Set<int> selected) {
    final items = visible(kind, all, selected);
    final hidden = all.length - items.length;
    final q = search.trim();
    final exists = all.values.any((l) => l.name.toLowerCase() == q.toLowerCase());
    final l = context.l10n;
    if (items.isEmpty && (kind != LabelKind.tag || q.isEmpty)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(kind.title(context), style: context.text.titleSmall?.copyWith(color: context.colors.primary)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                _ToggleChip(
                  label: item.name,
                  selected: selected.contains(item.id),
                  color: kind == LabelKind.tag ? item.color : null,
                  textColor: kind == LabelKind.tag ? item.textColor : null,
                  onTap: () => kind == LabelKind.tag ? toggleTag(item.id) : choose(kind, item.id),
                ),
              if (hidden > 0 && q.isEmpty)
                ActionChip(
                  avatar: const Icon(Icons.expand_more, size: 18),
                  label: Text(l.docsQuickShowAll(hidden)),
                  onPressed: () => setState(() => expanded.add(kind)),
                ),
              if (kind == LabelKind.tag && q.isNotEmpty && !exists)
                ActionChip(
                  avatar: creating
                      ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.add, size: 18),
                  label: Text(l.docsQuickCreateTag(q)),
                  onPressed: creating ? null : () => createTag(q),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lookup = ref.watch(lookupProvider).value ?? const Lookup();
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.docsQuickEdit, style: context.text.titleLarge),
                      Text(
                        doc.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: pending > 0
                      ? const Padding(
                          key: ValueKey('busy'),
                          padding: EdgeInsets.all(12),
                          child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : IconButton(
                          key: const ValueKey('done'),
                          tooltip: l.actionClose,
                          icon: const Icon(Icons.check),
                          onPressed: () => Navigator.pop(context),
                        ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: TextField(
              controller: searchField,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search),
                hintText: l.docsQuickSearch,
                suffixIcon: search.isEmpty
                    ? null
                    : IconButton(
                        tooltip: l.docsClear,
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          searchField.clear();
                          setState(() => search = '');
                        },
                      ),
              ),
              onChanged: (v) => setState(() => search = v.trim()),
              onSubmitted: (v) {
                final q = v.trim();
                final match = lookup.tags.values.where((t) => t.name.toLowerCase() == q.toLowerCase()).firstOrNull;
                if (match != null) {
                  toggleTag(match.id);
                } else if (q.isNotEmpty) {
                  createTag(q);
                }
              },
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 20),
              children: [
                section(LabelKind.tag, lookup.tags, doc.tags.toSet()),
                section(LabelKind.correspondent, lookup.correspondents, {?doc.correspondent}),
                section(LabelKind.documentType, lookup.documentTypes, {?doc.documentType}),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Chip in the tag colour when selected, outlined with a colour dot otherwise.
class _ToggleChip extends StatelessWidget {
  const _ToggleChip({required this.label, required this.selected, required this.onTap, this.color, this.textColor});
  final String label;
  final bool selected;
  final String? color;
  final String? textColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = parseHexColor(color, context.colors.primaryContainer);
    final fg = color == null
        ? context.colors.onPrimaryContainer
        : parseHexColor(
            textColor,
            ThemeData.estimateBrightnessForColor(bg) == Brightness.dark ? Colors.white : Colors.black,
          );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? bg : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: selected ? BorderSide.none : BorderSide(color: context.colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: AnimatedPadding(
            duration: const Duration(milliseconds: 150),
            padding: EdgeInsets.fromLTRB(selected ? 8 : 10, 7, 12, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected)
                  Icon(Icons.check, size: 16, color: fg)
                else if (color != null)
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  ),
                const SizedBox(width: 6),
                Text(label, style: context.text.labelLarge?.copyWith(color: selected ? fg : context.colors.onSurface)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
