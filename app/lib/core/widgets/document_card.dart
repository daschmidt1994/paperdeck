import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../data/repository.dart';
import '../storage/app_settings.dart';
import '../storage/offline_ids.dart';
import 'common.dart';
import 'document_thumbnail.dart';

/// Document entry used by the document list, inbox and search results.
/// Layout follows the reference design: thumbnail left, two-line title, correspondent, date and tag chips.
class DocumentCard extends ConsumerWidget {
  const DocumentCard({
    super.key,
    required this.document,
    this.mode = DocumentViewMode.detailed,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.trailing,
    this.highlight,
    this.hero = false,
    this.onQuickEdit,
  });

  final Document document;
  final DocumentViewMode mode;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final Widget? trailing;

  /// Optional search highlight snippet (plain text).
  final String? highlight;
  final bool hero;

  /// Tapping the correspondent line or the tag row opens the quick editor instead of the document.
  final VoidCallback? onQuickEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lookup = ref.watch(lookupProvider).value ?? const Lookup();
    final correspondent = document.correspondent == null ? null : lookup.correspondents[document.correspondent];
    final type = document.documentType == null ? null : lookup.documentTypes[document.documentType];
    final tags = document.tags.map((id) => lookup.tags[id]).whereType<Label>().toList();
    final version = document.modified?.toIso8601String() ?? '';
    final bg = selected ? context.colors.secondaryContainer : null;
    final offline = ref.watch(offlineIdsProvider).value?.contains(document.id) ?? false;

    Widget thumbnail(Widget child) => hero ? Hero(tag: 'document-${document.id}', child: child) : child;
    if (mode == DocumentViewMode.grid) {
      return Card(
        color: bg,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    thumbnail(DocumentThumbnail(docId: document.id, version: version, radius: 0)),
                    if (selected)
                      Positioned(top: 8, right: 8, child: Icon(Icons.check_circle, color: context.colors.primary)),
                    if (offline)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Tooltip(
                          message: context.l10n.docsOfflineBadge,
                          child: CircleAvatar(
                            radius: 12,
                            backgroundColor: context.colors.surface,
                            child: Icon(Icons.offline_pin, size: 18, color: context.colors.primary),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [correspondent?.name, formatDate(context, document.created)].whereType<String>().join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final compact = mode == DocumentViewMode.compact;
    Widget quick(Widget child) =>
        onQuickEdit == null ? child : InkWell(onTap: onQuickEdit, borderRadius: BorderRadius.circular(8), child: child);
    Widget fact(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: context.colors.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(
          child: Text(text, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
        ),
      ],
    );
    return Card(
      color: bg,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: EdgeInsets.all(compact ? 10 : 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  thumbnail(
                    DocumentThumbnail(
                      docId: document.id,
                      version: version,
                      width: compact ? 44 : 76,
                      height: compact ? 56 : 100,
                      radius: compact ? 8 : 12,
                    ),
                  ),
                  if (selected)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: context.colors.primary.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(compact ? 8 : 12),
                        ),
                        child: Icon(Icons.check, color: context.colors.onPrimary),
                      ),
                    ),
                ],
              ),
              SizedBox(width: compact ? 12 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: (compact ? context.text.titleSmall : context.text.titleMedium)?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (correspondent != null || (!compact && type != null))
                      quick(
                        Text(
                          [correspondent?.name, if (!compact) type?.name].whereType<String>().join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                        ),
                      ),
                    if (document.created != null || document.archiveSerialNumber != null || offline)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 2,
                          children: [
                            if (document.created != null)
                              fact(Icons.calendar_today_outlined, formatDate(context, document.created)),
                            if (document.archiveSerialNumber != null)
                              fact(Icons.tag, '${document.archiveSerialNumber}'),
                            if (offline) fact(Icons.offline_pin, context.l10n.docsOfflineBadge),
                          ],
                        ),
                      ),
                    if (highlight != null && highlight!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          highlight!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(fontStyle: FontStyle.italic),
                        ),
                      ),
                    if (!compact && (tags.isNotEmpty || onQuickEdit != null))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: quick(
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final t in tags.take(4))
                                  TagChip(name: t.name, color: t.color, textColor: t.textColor),
                                if (tags.length > 4) TagChip(name: '+${tags.length - 4}'),
                                if (onQuickEdit != null)
                                  Tooltip(
                                    message: context.l10n.docsQuickEdit,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: context.colors.outlineVariant),
                                      ),
                                      child: Icon(
                                        Icons.edit_outlined,
                                        size: 16,
                                        color: context.colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
