import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/data/repository.dart';

final inboxCountProvider = FutureProvider<int>((ref) async {
  final stats = await ref.watch(statisticsProvider.future);
  return stats.data.documentsInbox ?? 0;
});

const inboxQuery = DocumentQuery(inInbox: true, sortField: SortField.added, sortReverse: true);

final inboxProvider = FutureProvider.autoDispose<Cached<Paginated<Document>>>((ref) {
  final client = ref.watch(clientProvider);
  return cachedFetch(
    ref,
    key: 'inbox.page1',
    fetch: () => client.documents(inboxQuery),
    encode: (page) => {
      'count': page.count,
      'results': [for (final doc in page.results) doc.toJson()],
    },
    decode: (json) => Paginated.fromJson(json! as Map<String, dynamic>, Document.fromJson),
  );
});

/// An accepted bulk edit can still be queued. Check completion before offering
/// Undo so the two jobs cannot run in reverse order.
Future<TaskStatus> editInboxTags(PaperlessClient client, List<int>? ids, List<int> tags, {bool undo = false}) async {
  final task = ids == null
      ? await client.clearInboxTags(tags)
      : await client.bulkEdit(ids, 'modify_tags', {
          'add_tags': undo ? tags : <int>[],
          'remove_tags': undo ? <int>[] : tags,
        });
  if (task == null || task.isEmpty) return TaskStatus.success;
  for (var attempt = 0; attempt < 6; attempt++) {
    if (attempt > 0) {
      await Future<void>.delayed(Duration(milliseconds: 300 * attempt));
    }
    try {
      final result = (await client.tasks(taskId: task)).where((t) => t.taskId == task).firstOrNull;
      if (result != null && result.isFinished) return result.status;
    } on ApiException {
      // The write was accepted even if the user cannot read task status.
      break;
    }
  }
  // A user may be allowed to edit documents without permission to view
  // tasks. For one swipe we can still verify the change on the document.
  if (ids != null && ids.length == 1) {
    try {
      final doc = await client.document(ids.single);
      if (doc.id == ids.single && tags.every((tag) => doc.tags.contains(tag) == undo)) {
        return TaskStatus.success;
      }
    } on ApiException {
      // The edit was accepted but its result is still unknown.
    }
  }
  return TaskStatus.pending;
}
