import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import '../documents/document_results.dart';
import '../upload/task_groups.dart';

/// Polls a server task until it finishes. Returns null when its outcome cannot be determined (no permission to
/// read tasks, task not listed or still running after [attempts]).
Future<PaperlessTask?> waitForTask(
  PaperlessClient client,
  String taskId, {
  int attempts = 40,
  Duration step = const Duration(seconds: 1),
}) async {
  for (var i = 0; i < attempts; i++) {
    // 1, 2, 4, then every 8 steps: about five minutes with the defaults.
    await Future<void>.delayed(step * (i < 3 ? 1 << i : 8));
    try {
      final task = (await client.tasks(taskId: taskId)).where((t) => t.taskId == taskId).firstOrNull;
      if (task != null && task.isFinished) return task;
    } on ApiException catch (e) {
      if (!e.isOfflineError) return null;
    }
  }
  return null;
}

/// Reports an accepted edit/reprocess request and follows its task. Everything needed from [context] is captured
/// up front, so the screen that started the request may be closed afterwards.
void followDocumentTask(
  BuildContext context, {
  required PaperlessClient client,
  required String? taskId,
  required String queuedMessage,
  required String doneMessage,
  bool offerDocumentList = false,
  VoidCallback? onChanged,
}) {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final router = GoRouter.maybeOf(context);
  final action = offerDocumentList && router != null
      ? SnackBarAction(label: l.pagesOpenList, onPressed: () => router.go(Routes.documents))
      : null;

  void show(String message, [SnackBarAction? action]) {
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      // A snackbar with an action would otherwise stay until dismissed.
      ..showSnackBar(SnackBar(content: Text(message), action: action, persist: false));
  }

  void refresh() {
    // The user may have switched accounts while the server was busy.
    if (container.read(sessionProvider).value?.client != client) return;
    container.invalidate(documentsPageProvider);
    container.invalidate(statisticsProvider);
    onChanged?.call();
  }

  show(queuedMessage, action);
  if (taskId == null) {
    refresh();
    return;
  }
  unawaited(() async {
    final task = await waitForTask(client, taskId);
    try {
      if (container.read(sessionProvider).value?.client != client) return;
      container.invalidate(tasksProvider);
      if (task == null) return;
      if (task.status == TaskStatus.success) {
        refresh();
        show(doneMessage, action);
      } else {
        show(l.pagesTaskFailed(task.result ?? l.errorUnknown));
      }
    } on StateError {
      // The app was torn down in the meantime.
    }
  }());
}
