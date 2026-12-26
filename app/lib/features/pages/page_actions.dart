import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import 'document_task.dart';
import 'page_editor_screen.dart';

/// Opens the page editor and follows the accepted request. [onChanged] is called when the document was replaced
/// (or a new version added); [onOriginalDeleted] right after a request that removes the original was accepted.
Future<void> editDocumentPages(
  BuildContext context,
  WidgetRef ref,
  Document doc, {
  required VoidCallback onChanged,
  required VoidCallback onOriginalDeleted,
}) async {
  final client = ref.read(clientProvider);
  final result = await Navigator.push<PageEditResult>(
    context,
    MaterialPageRoute(builder: (_) => PageEditorScreen(document: doc)),
  );
  if (result == null || !context.mounted) return;
  final l = context.l10n;
  final options = result.options;
  followDocumentTask(
    context,
    client: client,
    taskId: result.taskId,
    queuedMessage: options.deleteOriginal ? l.pagesQueuedDelete : l.pagesQueued,
    doneMessage: options.updateDocument ? l.pagesDoneReplaced : l.pagesDoneNew,
    offerDocumentList: !options.updateDocument,
    onChanged: onChanged,
  );
  if (options.deleteOriginal) onOriginalDeleted();
}

/// Confirms and queues OCR + matching again. Returns whether the server accepted the request.
Future<bool> reprocessDocuments(BuildContext context, WidgetRef ref, List<int> ids, {VoidCallback? onChanged}) async {
  final l = context.l10n;
  final client = ref.read(clientProvider);
  final confirmed = await confirmDialog(
    context,
    title: l.pagesReprocessTitle(ids.length),
    message: l.pagesReprocessMessage,
    confirmLabel: l.pagesReprocess,
  );
  if (!confirmed || !context.mounted || ref.read(clientProvider) != client) return false;
  final taskId = await client.reprocess(ids);
  if (!context.mounted) return true;
  followDocumentTask(
    context,
    client: client,
    taskId: taskId,
    queuedMessage: l.pagesReprocessQueued,
    doneMessage: l.pagesReprocessDone,
    onChanged: onChanged,
  );
  return true;
}
