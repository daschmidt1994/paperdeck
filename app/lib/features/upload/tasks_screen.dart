// Tasks screen: list Paperless tasks (running, failed, finished) and the offline upload queue.
//
// Opened from settings → account → "Aufgaben" (Tasks). Shows:
// - Offline queue (top section): pending uploads that failed due to network errors
// - Running tasks: active Paperless consumption tasks with progress
// - Failed tasks: tasks that failed with error messages
// - Finished tasks: successful uploads with "Open document" action
//
// Pull-to-refresh, empty/error states, tap to open document, dismiss/acknowledge.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import 'upload_controller.dart';

/// Paperless consumption tasks (GET /api/tasks/): pending, failed and finished uploads.
class TasksScreen extends ConsumerWidget {
  const TasksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(
        title: Text(l.taskTitle),
        actions: [
          // Refresh
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () async {
              await ref.refresh(uploadNotifierProvider);
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await ref.refresh(uploadNotifierProvider);
        },
        child: Column(
          children: [
            // Offline queue section
            _QueueSection(),
            const Divider(height: 1),
            // Tasks grouped by status
            Expanded(
              child: _TasksGrouped(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Offline queue section at the top.
class _QueueSection extends ConsumerWidget {
  const _QueueSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final colors = context.colors;
    final state = ref.watch(uploadNotifierProvider);

    final queued = state.value.queuedUploads;
    if (queued.isEmpty) return const SizedBox.shrink();

    return Card(
      margin: const EdgeInsets.all(16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.taskQueue,
              style: context.text.titleSmall?.copyWith(color: colors.primary, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            ...queued.map((upload) => _QueueItem(upload: upload)),
          ],
        ),
      ),
    );
  }
}

/// Single queue item with retry/delete actions.
class _QueueItem extends ConsumerWidget {
  const _QueueItem({required this.upload});

  final TrackedUpload upload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final colors = context.colors;

    return ListTile(
      leading: const Icon(Icons.cloud_off_outlined),
      title: Text(upload.fileName),
      subtitle: Text(upload.error ?? 'Queued for upload'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: () => ref.read(uploadNotifierProvider.notifier).retryQueued(upload.id),
            child: Text(l.taskQueueRetry),
          ),
          TextButton(
            onPressed: () => ref.read(uploadNotifierProvider.notifier).removeQueued(upload.id),
            child: Text(l.taskQueueDelete),
          ),
        ],
      ),
    );
  }
}

/// Tasks grouped by status: running, failed, finished.
class _TasksGrouped extends ConsumerWidget {
  const _TasksGrouped();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final colors = context.colors;
    final state = ref.watch(uploadNotifierProvider);

    final running = state.value.runningUploads;
    final failed = state.value.failedUploads;
    final finished = state.value.finishedUploads;

    // Empty state
    if (running.isEmpty && failed.isEmpty && finished.isEmpty) {
      return Center(
        child: EmptyState(
          icon: Icons.task_alt_outlined,
          title: l.emptyTasks,
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Running tasks
        if (running.isNotEmpty) ...[
          SectionHeader(l.taskRunning),
          ...running.map((upload) => _TaskItem(upload: upload, context: context, ref: ref)),
          const SizedBox(height: 8),
        ],
        // Failed tasks
        if (failed.isNotEmpty) ...[
          SectionHeader(l.taskFailed),
          ...failed.map((upload) => _TaskItem(upload: upload, context: context, ref: ref)),
          const SizedBox(height: 8),
        ],
        // Finished tasks
        if (finished.isNotEmpty) ...[
          SectionHeader(l.taskFinished),
          ...finished.map((upload) => _TaskItem(upload: upload, context: context, ref: ref)),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

/// Single task item with status, details, and actions.
class _TaskItem extends ConsumerWidget {
  const _TaskItem({required this.upload, required this.context, required this.ref});

  final TrackedUpload upload;
  final BuildContext context;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final colors = context.colors;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // Status icon
                Icon(
                  upload.isRunning ? Icons.hourglass_empty : (upload.isSuccess ? Icons.check_circle : Icons.error_outline),
                  color: upload.isRunning ? colors.primary : (upload.isSuccess ? colors.tertiary : colors.error),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(upload.fileName, style: context.text.titleSmall),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Text(
                            formatDate(context, upload.createdAt),
                            style: context.text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                          ),
                          if (upload.doneAt != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              '→ ${formatDate(context, upload.doneAt)}',
                              style: context.text.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            // Error message
            if (upload.error != null) ...[
              const SizedBox(height: 8),
              Text(
                upload.error!,
                style: context.text.bodySmall?.copyWith(color: colors.error),
              ),
            ],
            // Actions
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (upload.isSuccess && upload.relatedDocumentIds.isNotEmpty) ...[
                  FilledButton.tonalIcon(
                    onPressed: () => _openDocument(context, upload.relatedDocumentIds.first),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(l.formOpenDocument),
                  ),
                  const SizedBox(width: 8),
                ],
                if (!upload.task!.acknowledged && upload.isFinished) ...[
                  TextButton(
                    onPressed: () => ref.read(uploadNotifierProvider.notifier).acknowledgeTasks([upload.task!.id]),
                    child: Text(l.taskAcknowledge),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _openDocument(BuildContext context, int docId) {
    // Navigate to document detail
    // This would use GoRouter in a real app
    debugPrint('Open document $docId');
  }
}
