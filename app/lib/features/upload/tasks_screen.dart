import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/storage/cache_db.dart';
import '../../core/widgets/common.dart';
import 'upload_controller.dart';

class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key});

  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  bool _saving = false;

  Future<void> _refresh() async {
    try {
      await Future.wait([ref.refresh(queuedUploadsProvider.future), ref.refresh(tasksProvider.future)]);
    } catch (_) {
      // Each section renders its own error and retry action.
    }
  }

  Future<void> _ack(List<int> ids) async {
    if (ids.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(clientProvider).acknowledgeTasks(ids);
      if (mounted) ref.invalidate(tasksProvider);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _time(DateTime date) =>
      DateFormat.yMd(Localizations.localeOf(context).toString()).add_Hm().format(date.toLocal());

  Future<void> _delete(QueuedUpload item) async {
    final l = context.l10n;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.uploadDelete),
        content: Text(item.name),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.actionCancel)),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.actionDelete, style: TextStyle(color: ctx.colors.error)),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    try {
      await ref.read(uploadControllerProvider.notifier).delete(item);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Widget _queued(QueuedUpload item, bool busy) {
    final l = context.l10n;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(item.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_time(item.created)),
            if (item.error != null)
              Text(item.error!.isEmpty ? l.uploadFailed : item.error!, style: TextStyle(color: context.colors.error)),
            if (busy) const LinearProgressIndicator(),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: l.actionRetry,
              onPressed: busy ? null : () => ref.read(uploadControllerProvider.notifier).retry(item),
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: l.actionDelete,
              onPressed: busy ? null : () => _delete(item),
              icon: const Icon(Icons.delete_outline),
              color: context.colors.error,
            ),
          ],
        ),
      ),
    );
  }

  Widget _task(PaperlessTask task) {
    final l = context.l10n;
    final (label, icon) = switch (task.status) {
      TaskStatus.pending => (l.uploadPending, Icons.schedule),
      TaskStatus.started => (l.uploadRunning, Icons.sync),
      TaskStatus.success => (l.uploadSuccess, Icons.check_circle_outline),
      TaskStatus.revoked => (l.uploadRevoked, Icons.cancel_outlined),
      TaskStatus.failure => (l.uploadFailures, Icons.error_outline),
      TaskStatus.unknown => (l.uploadUnknown, Icons.help_outline),
    };
    final failed = task.isFinished && task.status != TaskStatus.success;
    final doc = task.relatedDocumentIds.firstOrNull;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon, color: failed ? context.colors.error : context.colors.primary),
        title: Text(task.fileName ?? task.taskId),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: context.text.labelLarge),
            if (task.created != null) Text(l.uploadStartedAt(_time(task.created!))),
            if (task.done != null) Text(l.uploadDoneAt(_time(task.done!))),
            if (failed && task.result != null) Text(task.result!, style: TextStyle(color: context.colors.error)),
          ],
        ),
        onTap: task.status == TaskStatus.success && doc != null ? () => context.push(Routes.document(doc)) : null,
        trailing: task.isFinished
            ? IconButton(
                tooltip: l.uploadAck,
                onPressed: _saving ? null : () => _ack([task.id]),
                icon: const Icon(Icons.done),
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final queue = ref.watch(queuedUploadsProvider);
    final tasks = ref.watch(tasksProvider);
    final busy = ref.watch(
      uploadControllerProvider.select(
        (items) => items.where((e) => e.phase == UploadPhase.sending).map((e) => e.id).toSet(),
      ),
    );
    final finished = [
      for (final t in tasks.value ?? const <PaperlessTask>[])
        if (t.isFinished && !t.acknowledged) t.id,
    ];
    Widget group(String title, List<PaperlessTask> items) => SliverMainAxisGroup(
      slivers: [
        if (items.isNotEmpty) ...[
          SliverToBoxAdapter(child: SectionHeader(title)),
          SliverList.builder(itemCount: items.length, itemBuilder: (_, index) => _task(items[index])),
        ],
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(l.uploadTasks),
        actions: [
          if (finished.isNotEmpty)
            IconButton(
              onPressed: _saving ? null : () => _ack(finished),
              tooltip: l.uploadAckAll,
              icon: const Icon(Icons.done_all),
            ),
          IconButton(tooltip: l.actionRefresh, onPressed: _refresh, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverToBoxAdapter(
                      child: AsyncView(
                        value: queue,
                        onRetry: _refresh,
                        data: (items) => Column(
                          children: [
                            if (items.isNotEmpty) SectionHeader(l.uploadQueue),
                            for (final item in items) _queued(item, busy.contains(item.id)),
                          ],
                        ),
                      ),
                    ),
                    if (_saving || tasks.isRefreshing) const SliverToBoxAdapter(child: LinearProgressIndicator()),
                    tasks.when(
                      loading: () => const SliverToBoxAdapter(child: Center(child: CircularProgressIndicator())),
                      error: (error, _) => SliverToBoxAdapter(
                        child: ErrorView(error: error, onRetry: _refresh),
                      ),
                      data: (items) {
                        final visible = items.where((t) => !t.acknowledged);
                        if (visible.isEmpty && (queue.value?.isEmpty ?? false)) {
                          return SliverToBoxAdapter(
                            child: EmptyState(icon: Icons.task_alt, title: l.uploadEmpty),
                          );
                        }
                        return SliverMainAxisGroup(
                          slivers: [
                            group(l.uploadRunning, visible.where((t) => !t.isFinished).toList()),
                            group(
                              l.uploadFailures,
                              visible.where((t) => t.isFinished && t.status != TaskStatus.success).toList(),
                            ),
                            group(l.uploadFinished, visible.where((t) => t.status == TaskStatus.success).toList()),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
