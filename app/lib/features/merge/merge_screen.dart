import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/document_thumbnail.dart';
import '../documents/document_results.dart';

/// A null route result means cancelled. A queued 2.x merge has no task ID.
typedef QueuedMerge = ({String? taskId});

Future<void> trackMerge(BuildContext context, WidgetRef ref, PaperlessClient client, String? taskId) async {
  showSnack(context, context.l10n.mergeQueued);
  if (taskId == null) {
    invalidateDocuments(ref);
    return;
  }
  final deadline = DateTime.now().add(const Duration(minutes: 5));
  var seconds = 1;
  while (DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(Duration(seconds: seconds));
    if (!context.mounted || ref.read(clientProvider) != client) return;
    try {
      final tasks = await client.tasks(taskId: taskId);
      if (!context.mounted || ref.read(clientProvider) != client) return;
      final task = tasks.where((t) => t.taskId == taskId && t.isFinished).firstOrNull;
      if (task != null) {
        if (task.status == TaskStatus.success) {
          invalidateDocuments(ref);
        } else {
          showSnack(context, task.result?.isNotEmpty == true ? task.result! : context.l10n.mergeFailed);
        }
        return;
      }
    } on ApiException catch (e) {
      if (!context.mounted || ref.read(clientProvider) != client) return;
      if (!e.isOfflineError) {
        showErrorSnack(context, e);
        return;
      }
    }
    seconds = (seconds * 2).clamp(2, 10);
  }
  if (context.mounted && ref.read(clientProvider) == client) showSnack(context, context.l10n.mergePending);
}

class MergeScreen extends ConsumerStatefulWidget {
  const MergeScreen({super.key, required this.documents});

  final List<Document> documents;

  @override
  ConsumerState<MergeScreen> createState() => _MergeScreenState();
}

class _MergeScreenState extends ConsumerState<MergeScreen> {
  late final client = ref.read(clientProvider);
  late final documents = widget.documents.toList();
  late int? metadataId = documents.first.id;
  bool deleteOriginals = false;
  bool busy = false;

  bool get canDelete => client.supportsDeleteOriginals && documents.every((doc) => doc.userCanChange);

  // Paperless skips non-PDF sources unless archive_fallback is available (2.15+).
  bool needsArchive(Document doc) {
    if (doc.mimeType != null) return doc.mimeType != 'application/pdf';
    // Early 2.x serializers expose the original file name but omit mime_type.
    final name = doc.originalFileName;
    if (name != null && name.contains('.')) return !name.toLowerCase().endsWith('.pdf');
    return doc.hasArchive && client.apiVersion >= 7;
  }

  Future<void> submit() async {
    final l = context.l10n;
    if (busy) return;
    final delete = canDelete && deleteOriginals;
    if (delete &&
        !await confirmDialog(
          context,
          title: l.mergeConfirm,
          message: l.mergeConfirmBody,
          confirmLabel: l.mergeConfirmAction,
          destructive: true,
        )) {
      return;
    }
    if (!mounted || ref.read(clientProvider) != client) return;
    setState(() => busy = true);
    try {
      final id = await client.mergeDocuments(
        documents.map((doc) => doc.id).toList(),
        metadataDocumentId: metadataId,
        deleteOriginals: delete,
        archiveFallback: documents.any(needsArchive),
      );
      if (mounted) Navigator.pop<QueuedMerge>(context, (taskId: id));
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      showErrorSnack(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final unsupported = documents.any((doc) => needsArchive(doc) && (!doc.hasArchive || client.apiVersion < 7));
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: Text(l.mergeTitle), actions: [CountBadge(documents.length), const SizedBox(width: 16)]),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: busy,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: RadioGroup<int?>(
                    groupValue: metadataId,
                    onChanged: (id) => setState(() => metadataId = id),
                    child: ReorderableListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      buildDefaultDragHandles: false,
                      header: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(l.mergeReorder)),
                          SectionHeader(l.mergeMetadata),
                        ],
                      ),
                      itemCount: documents.length,
                      onReorderItem: (from, to) => setState(() => documents.insert(to, documents.removeAt(from))),
                      itemBuilder: (context, index) {
                        final doc = documents[index];
                        return Padding(
                          key: ValueKey(doc.id),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Card(
                            child: RadioListTile<int?>(
                              value: doc.id,
                              contentPadding: EdgeInsets.zero,
                              title: Row(
                                children: [
                                  DocumentThumbnail(
                                    docId: doc.id,
                                    version: doc.modified?.toIso8601String() ?? '',
                                    width: 40,
                                    height: 54,
                                    radius: 6,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      doc.title.isEmpty ? '#${doc.id}' : doc.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              secondary: ReorderableDragStartListener(
                                index: index,
                                child: Tooltip(
                                  message: l.mergeReorder,
                                  child: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.drag_handle)),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                      footer: Column(
                        children: [
                          RadioListTile<int?>(value: null, title: Text(l.mergeNone), contentPadding: EdgeInsets.zero),
                          if (canDelete)
                            SwitchListTile(
                              title: Text(l.mergeDelete),
                              value: deleteOriginals,
                              onChanged: (value) => setState(() => deleteOriginals = value),
                            ),
                          if (unsupported) Text(l.mergePdfRequired, style: TextStyle(color: context.colors.error)),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton.icon(
                    onPressed: busy || unsupported ? null : submit,
                    icon: busy
                        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.merge),
                    label: Text(l.mergeTitle),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
