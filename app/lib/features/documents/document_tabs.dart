import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/api/document_query.dart';
import '../../core/data/document_filter.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import 'custom_field_input.dart';
import 'document_results.dart';

String timestamp(BuildContext context, DateTime? time) =>
    time == null ? '' : DateFormat.yMd(Localizations.localeOf(context).toString()).add_Hm().format(time);

final _metadata = FutureProvider.autoDispose.family<Cached<Map<String, dynamic>>, int>((ref, id) {
  final client = ref.watch(clientProvider);
  return cachedFetch(
    ref,
    key: 'doc.$id.metadata',
    fetch: () => client.metadata(id),
    encode: (m) => m,
    decode: (m) => m as Map<String, dynamic>,
  );
}, retry: (_, _) => null);

class DocumentDetails extends ConsumerWidget {
  const DocumentDetails({super.key, required this.doc, required this.lookup});
  final Document doc;
  final Lookup lookup;
  void filter(BuildContext context, WidgetRef ref, {int? tag, int? correspondent}) {
    final q = ref.read(documentQueryProvider);
    ref
        .read(documentQueryProvider.notifier)
        .set(
          DocumentQuery(
            sortField: q.sortField,
            sortReverse: q.sortReverse,
            tagIds: {?tag},
            correspondentIds: {?correspondent},
          ),
        );
    context.go(Routes.documents);
  }

  Widget row(String name, Object? value, {VoidCallback? tap}) => ListTile(
    dense: true,
    title: Text(name),
    subtitle: Text(value == null || value == '' ? '—' : '$value'),
    onTap: tap,
    trailing: tap == null ? null : const Icon(Icons.chevron_right),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    String? label(Map<int, Label> map, int? id) => id == null ? null : map[id]?.name ?? '#$id';
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: Column(
            children: [
              row(l.docsTitleLabel, doc.title),
              row(
                l.docsCorrespondent,
                label(lookup.correspondents, doc.correspondent),
                tap: doc.correspondent == null ? null : () => filter(context, ref, correspondent: doc.correspondent),
              ),
              row(l.docsType, label(lookup.documentTypes, doc.documentType)),
              row(l.docsStoragePath, label(lookup.storagePaths, doc.storagePath)),
              ListTile(
                title: Text(l.docsTags),
                subtitle: Wrap(
                  spacing: 6,
                  children: [
                    if (doc.tags.isEmpty) const Text('—'),
                    for (final id in doc.tags)
                      ActionChip(
                        label: Text(label(lookup.tags, id)!),
                        onPressed: () => filter(context, ref, tag: id),
                      ),
                  ],
                ),
              ),
              row(l.docsCreated, formatDate(context, doc.created)),
              row(l.docsAdded, timestamp(context, doc.added)),
              row(l.docsModified, timestamp(context, doc.modified)),
              row(l.docsOwner, doc.owner),
              row(l.docsAsn, doc.archiveSerialNumber),
              row(l.docsPageCount, doc.pageCount),
              row(l.docsMimeType, doc.mimeType),
              row(l.docsOriginalFilename, doc.originalFileName),
              row(l.docsArchivedFilename, doc.archivedFileName),
            ],
          ),
        ),
        if (doc.customFields.isNotEmpty) SectionHeader(l.docsCustomFields),
        for (final entry in doc.customFields) custom(context, entry),
        AsyncView(
          value: ref.watch(_metadata(doc.id)),
          onRetry: () => ref.invalidate(_metadata(doc.id)),
          data: (result) {
            final m = result.data;
            Widget file(bool archive) {
              final prefix = archive ? 'archive' : 'original';
              final size = m['${prefix}_size'];
              return ExpansionTile(
                title: Text(archive ? l.docsArchive : l.docsOriginal),
                children: [
                  row(l.docsMediaFilename, m[archive ? 'archive_media_filename' : 'media_filename']),
                  if (!archive) row(l.docsOriginalFilename, m['original_filename']),
                  if (!archive) row(l.docsMimeType, m['original_mime_type']),
                  if (size is int) row(l.docsSize, formatBytes(size)),
                  row(l.docsChecksum, m['${prefix}_checksum']),
                  for (final e in (m['${prefix}_metadata'] as List? ?? []).whereType<Map>())
                    row([e['prefix'], e['key']].whereType<String>().where((s) => s.isNotEmpty).join('.'), e['value']),
                ],
              );
            }

            return Column(
              children: [
                if (result.fromCache) OfflineBanner(updatedAt: result.updatedAt),
                row(l.docsLanguage, m['lang']),
                for (final code in (m['barcodes'] as List? ?? []).whereType<Map>())
                  row('${l.docsBarcodes} · ${code['format']} (#${code['page']})', code['value']),
                file(false),
                if (m['has_archive_version'] == true) file(true),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget custom(BuildContext context, CustomFieldValue entry) {
    final f = lookup.customFields[entry.field];
    if (f == null) return row('#${entry.field}', entry.value);
    if (f.dataType == CustomFieldType.documentlink && entry.value is List) {
      return ListTile(
        title: Text(f.name),
        subtitle: Wrap(
          children: [
            for (final id in (entry.value as List).whereType<int>())
              ActionChip(label: Text('#$id'), onPressed: () => context.push(Routes.document(id))),
          ],
        ),
      );
    }
    return row(f.name, customLabel(context, f, entry.value));
  }
}

class DocumentContent extends StatelessWidget {
  const DocumentContent({super.key, required this.doc});
  final Document doc;
  @override
  Widget build(BuildContext context) {
    final text = doc.content ?? '';
    final l = context.l10n;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (text.isEmpty)
          EmptyState(icon: Icons.text_snippet_outlined, title: l.docsNoText)
        else ...[
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.copy),
              label: Text(l.docsCopy),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (context.mounted) showSnack(context, l.docsCopied);
              },
            ),
          ),
          SelectableText(text),
        ],
      ],
    );
  }
}

final _notes = FutureProvider.autoDispose.family<Cached<List<Note>>, int>((ref, id) {
  final client = ref.watch(clientProvider);
  return cachedFetch(
    ref,
    key: 'doc.$id.notes',
    fetch: () => client.notes(id),
    encode: (notes) => notes.map((n) => n.toJson()).toList(),
    decode: (items) => (items as List).cast<Map<String, dynamic>>().map(Note.fromJson).toList(),
  );
}, retry: (_, _) => null);

class DocumentNotes extends ConsumerStatefulWidget {
  const DocumentNotes({super.key, required this.doc, required this.changed});
  final Document doc;
  final VoidCallback changed;
  @override
  ConsumerState<DocumentNotes> createState() => _DocumentNotesState();
}

class _DocumentNotesState extends ConsumerState<DocumentNotes> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  final input = TextEditingController();
  bool busy = false;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> mutate([int? note]) async {
    if (busy) return;
    final l = context.l10n;
    if (note != null &&
        !await confirmDialog(context, title: l.docsDeleteNote, confirmLabel: l.actionDelete, destructive: true)) {
      return;
    }
    if (!mounted) return;
    final id = widget.doc.id;
    final client = ref.read(clientProvider);
    setState(() => busy = true);
    try {
      if (note == null) {
        await client.addNote(id, input.text.trim());
      } else {
        await client.deleteNote(id, note);
      }
      if (!mounted) return;
      if (note == null) input.clear();
      ref.invalidate(_notes(id));
      invalidateDocuments(ref);
      widget.changed();
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final doc = widget.doc;
    final l = context.l10n;
    return Column(
      children: [
        Expanded(
          child: AsyncView(
            value: ref.watch(_notes(doc.id)),
            onRetry: () => ref.invalidate(_notes(doc.id)),
            data: (notes) => ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (notes.fromCache) OfflineBanner(updatedAt: notes.updatedAt),
                if (notes.data.isEmpty) EmptyState(icon: Icons.sticky_note_2_outlined, title: l.docsNoNotes),
                for (final n in notes.data)
                  ListTile(
                    title: Text(n.note),
                    subtitle: Text([?n.user, timestamp(context, n.created)].join(' · ')),
                    trailing: doc.userCanChange
                        ? IconButton(
                            tooltip: l.actionDelete,
                            icon: const Icon(Icons.delete_outline),
                            onPressed: busy ? null : () => mutate(n.id),
                          )
                        : null,
                  ),
              ],
            ),
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        if (doc.userCanChange)
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: input,
              enabled: !busy,
              maxLines: 3,
              minLines: 1,
              decoration: InputDecoration(
                hintText: l.docsAddNote,
                suffixIcon: ValueListenableBuilder(
                  valueListenable: input,
                  builder: (_, v, _) => IconButton(
                    tooltip: l.docsAddNote,
                    icon: const Icon(Icons.send_outlined),
                    onPressed: busy || v.text.trim().isEmpty ? null : () => mutate(),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
