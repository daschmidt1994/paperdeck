import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../data/repository.dart';
import '../storage/app_settings.dart';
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lookup = ref.watch(lookupProvider).value ?? const Lookup();
    final correspondent = document.correspondent == null ? null : lookup.correspondents[document.correspondent];
    final type = document.documentType == null ? null : lookup.documentTypes[document.documentType];
    final tags = document.tags.map((id) => lookup.tags[id]).whereType<Label>().toList();
    final version = document.modified?.toIso8601String() ?? '';
    final bg = selected ? context.colors.secondaryContainer : null;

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
                    if (correspondent != null || type != null)
                      Text(
                        [correspondent?.name, if (!compact) type?.name].whereType<String>().join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
                      ),
                    if (document.created != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          children: [
                            Icon(Icons.calendar_today_outlined, size: 14, color: context.colors.onSurfaceVariant),
                            const SizedBox(width: 4),
                            Text(
                              formatDate(context, document.created),
                              style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                            ),
                            if (document.archiveSerialNumber != null) ...[
                              const SizedBox(width: 10),
                              Icon(Icons.tag, size: 14, color: context.colors.onSurfaceVariant),
                              Text(
                                '${document.archiveSerialNumber}',
                                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                              ),
                            ],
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
                    if (!compact && tags.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final t in tags.take(4)) TagChip(name: t.name, color: t.color, textColor: t.textColor),
                            if (tags.length > 4) TagChip(name: '+${tags.length - 4}'),
                          ],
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
