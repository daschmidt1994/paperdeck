import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/widgets/common.dart';
import '../push/hosted/hosted_config.dart';
import 'reminder_editor.dart';
import 'reminder_labels.dart';
import 'reminder_model.dart';
import 'reminders_providers.dart';

/// Short explanation + button to the push pairing flow, shown wherever reminders need a paired push server.
class RemindersNotPaired extends ConsumerWidget {
  const RemindersNotPaired({super.key, this.closeInstead = false, this.onOpen});

  /// Replaces the default action (e.g. to close a bottom sheet first).
  final VoidCallback? onOpen;

  /// Pop back to the settings screen it was opened from instead of pushing a second one.
  final bool closeInstead;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return EmptyState(
      icon: Icons.notifications_off_outlined,
      title: l.remindersNotPaired,
      message: ref.watch(hostedConfigProvider).available
          ? l.hostedpushRemindersSetupHint
          : l.remindersNotPairedHint,
      action: FilledButton.icon(
        onPressed:
            onOpen ??
            () => closeInstead
                ? Navigator.of(context).maybePop()
                : context.push(Routes.settings),
        icon: const Icon(Icons.settings_outlined),
        label: Text(l.remindersOpenPushSettings),
      ),
    );
  }
}

/// Reminders & deadlines of the active account (managed on the paired push server).
class RemindersScreen extends ConsumerWidget {
  const RemindersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final backend = ref.watch(reminderBackendProvider);
    final paired = (backend.value ?? ReminderBackend.none) != ReminderBackend.none;
    return Scaffold(
      appBar: AppBar(title: Text(l.remindersTitle)),
      floatingActionButton: paired
          ? FloatingActionButton.extended(
              onPressed: () => openReminderEditor(context, ref),
              icon: const Icon(Icons.add),
              label: Text(l.remindersNew),
            )
          : null,
      body: backend.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(error: e),
        data: (b) => b == ReminderBackend.none
            ? const RemindersNotPaired(closeInstead: true)
            : const _List(),
      ),
    );
  }
}

Future<void> openReminderEditor(
  BuildContext context,
  WidgetRef ref, [
  Reminder? reminder,
]) async {
  final changed = await Navigator.push<bool>(
    context,
    MaterialPageRoute(builder: (_) => ReminderEditor(reminder: reminder)),
  );
  if (changed == true) ref.invalidate(remindersProvider);
}

class _List extends ConsumerWidget {
  const _List();

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    Reminder r,
    bool value,
  ) async {
    try {
      await ref.read(reminderActionsProvider).setEnabled(r.id, value);
    } catch (e) {
      if (context.mounted) showErrorSnack(context, e);
    }
    ref.invalidate(remindersProvider);
  }

  Future<bool> _delete(BuildContext context, WidgetRef ref, Reminder r) async {
    final l = context.l10n;
    if (!await confirmDialog(
      context,
      title: l.remindersDeleteTitle,
      message: r.name,
      confirmLabel: l.actionDelete,
      destructive: true,
    )) {
      return false;
    }
    try {
      await ref.read(reminderActionsProvider).delete(r.id);
      ref.invalidate(remindersProvider);
      if (context.mounted) showSnack(context, l.remindersDeleted);
      return true;
    } catch (e) {
      if (context.mounted) showErrorSnack(context, e);
      return false;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final value = ref.watch(remindersProvider);
    return AsyncView<List<Reminder>>(
      value: value,
      onRetry: () => ref.invalidate(remindersProvider),
      data: (items) => RefreshIndicator(
        onRefresh: () async {
          final _ = await ref.refresh(remindersProvider.future);
        },
        child: items.isEmpty
            ? LayoutBuilder(
                builder: (context, box) => ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    SizedBox(
                      height: box.maxHeight,
                      child: EmptyState(
                        icon: Icons.event_available_outlined,
                        title: l.remindersEmpty,
                        message: l.remindersEmptyHint,
                      ),
                    ),
                  ],
                ),
              )
            : ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final r = items[i];
                  return Dismissible(
                    key: ValueKey(r.id),
                    direction: DismissDirection.endToStart,
                    confirmDismiss: (_) => _delete(context, ref, r),
                    background: Container(
                      color: context.colors.error,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Icon(
                        Icons.delete_outline,
                        color: context.colors.onError,
                      ),
                    ),
                    child: ReminderTile(
                      r,
                      onTap: () => openReminderEditor(context, ref, r),
                      onToggle: (v) => _toggle(context, ref, r, v),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class ReminderTile extends StatelessWidget {
  const ReminderTile(
    this.reminder, {
    super.key,
    required this.onTap,
    required this.onToggle,
  });
  final Reminder reminder;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final r = reminder;
    final preset = ReminderPreset.of(r);
    final next = r.nextRunAt;
    final last = r.lastFiredAt;
    final muted = context.text.bodySmall?.copyWith(
      color: context.colors.onSurfaceVariant,
    );
    return ListTile(
      leading: Icon(preset.icon),
      title: Text(r.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      isThreeLine: true,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(preset.label(context), style: muted),
          if (r.enabled)
            Text(
              next == null
                  ? l.remindersNoNextRun
                  : l.remindersNextRun(formatReminderTime(context, next)),
              style: muted,
            ),
          if (last != null)
            Text(
              l.remindersLastFired(formatReminderTime(context, last)),
              style: muted,
            ),
          if (r.lastError != null && r.lastError!.isNotEmpty)
            Text(
              r.lastError!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall?.copyWith(
                color: context.colors.error,
              ),
            ),
        ],
      ),
      trailing: Switch(value: r.enabled, onChanged: onToggle),
      onTap: onTap,
    );
  }
}
