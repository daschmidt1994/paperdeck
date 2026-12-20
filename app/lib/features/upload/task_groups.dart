import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';

enum TaskGroup {
  running([TaskStatus.pending, TaskStatus.started]),
  failed([TaskStatus.failure, TaskStatus.revoked]),
  finished([TaskStatus.success]);

  const TaskGroup(this.statuses);
  final List<TaskStatus> statuses;
}

typedef TaskPages = Map<TaskGroup, Paginated<PaperlessTask>>;

final tasksProvider = AsyncNotifierProvider.autoDispose<TaskGroups, TaskPages>(TaskGroups.new);

class TaskGroups extends AsyncNotifier<TaskPages> {
  final _pages = <TaskGroup, int>{};

  @override
  Future<TaskPages> build() async {
    _pages.clear();
    final client = ref.watch(clientProvider);
    if (client.apiVersion < 10) {
      // Older versions return an unpaginated list with uppercase statuses.
      final tasks = await client.tasks(acknowledged: false);
      return {for (final group in TaskGroup.values) group: _legacyGroup(tasks, group)};
    }
    // Query groups independently so a large success history never hides failures.
    final pages = await Future.wait([
      for (final group in TaskGroup.values) client.taskPage(acknowledged: false, statuses: group.statuses),
    ]);
    return Map.fromIterables(TaskGroup.values, pages);
  }

  Paginated<PaperlessTask> _legacyGroup(List<PaperlessTask> tasks, TaskGroup group) {
    final results = tasks
        .where(
          (t) => !t.acknowledged && (group.statuses.contains(t.status) || group == TaskGroup.running && !t.isFinished),
        )
        .toList();
    return Paginated(count: results.length, results: results);
  }

  Future<void> more(TaskGroup group) async {
    final session = ref;
    final previous = state.requireValue;
    final current = previous[group]!;
    if (!current.hasMore) return;
    final page = (_pages[group] ?? 1) + 1;
    final batch = await ref.read(clientProvider).taskPage(acknowledged: false, statuses: group.statuses, page: page);
    if (!session.mounted || state.value != previous) return;
    _pages[group] = page;
    final unique = {
      for (final t in [...current.results, ...batch.results]) t.id: t,
    };
    state = AsyncData({
      ...previous,
      group: Paginated(count: batch.count, results: unique.values.toList(), next: batch.next),
    });
  }
}

/// Collect IDs before acknowledging anything, so removing rows cannot shift subsequent pages.
/// The server's unfiltered "all" option would also target tasks outside the finished groups.
Future<void> acknowledgeFinished(PaperlessClient client, TaskPages groups) async {
  final ids = <int>{};
  for (final group in [TaskGroup.failed, TaskGroup.finished]) {
    var batch = groups[group]!;
    var page = 1;
    if (batch.hasMore) {
      // Use larger pages only for the explicit bulk action.
      batch = await client.taskPage(acknowledged: false, statuses: group.statuses, pageSize: 500);
    }
    while (true) {
      ids.addAll(batch.results.where((t) => t.isFinished && !t.acknowledged).map((t) => t.id));
      if (!batch.hasMore || batch.results.isEmpty) break;
      batch = await client.taskPage(acknowledged: false, statuses: group.statuses, page: ++page, pageSize: 500);
    }
  }
  if (ids.isNotEmpty) await client.acknowledgeTasks(ids.toList());
}
