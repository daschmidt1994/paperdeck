import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../notifications/notifications_providers.dart';
import '../push/push_server_client.dart';
import '../push/push_server_store.dart';
import 'reminder_model.dart';

/// Reminder calls against the paired push server of the active account.
class ReminderActions {
  ReminderActions(this._ref);
  final Ref _ref;

  Future<T> _with<T>(
    Future<T> Function(PushServerClient api, PushServerConnection c) body,
  ) async {
    final c = await _ref.read(pushConnectionProvider.future);
    if (c == null) throw StateError('push server not paired');
    final api = _ref.read(pushClientFactoryProvider)(c);
    try {
      return await body(api, c);
    } finally {
      api.close();
    }
  }

  /// Reminders of the paired Paperless instance, soonest first (disabled and finished ones last).
  Future<List<Reminder>> list() => _with((api, c) async {
    final all = [
      for (final j in await api.listReminders()) Reminder.fromJson(j),
    ];
    final mine = all.where((r) => r.instanceId == c.instanceId).toList();
    mine.sort((a, b) {
      if (a.enabled != b.enabled) return a.enabled ? -1 : 1;
      final x = a.nextRunAt, y = b.nextRunAt;
      if (x == null || y == null) {
        return x == y ? a.name.compareTo(b.name) : (x == null ? 1 : -1);
      }
      return x.compareTo(y);
    });
    return mine;
  });

  Future<Reminder> create(ReminderDraft draft) => _with(
    (api, c) async => Reminder.fromJson(
      await api.createReminder(draft.toCreate(c.instanceId!)),
    ),
  );

  Future<Reminder> update(String id, ReminderDraft draft) => _with(
    (api, _) async =>
        Reminder.fromJson(await api.patchReminder(id, draft.toPatch())),
  );

  Future<void> setEnabled(String id, bool enabled) =>
      _with((api, _) => api.patchReminder(id, {'enabled': enabled}));

  Future<void> delete(String id) => _with((api, _) => api.deleteReminder(id));
}

final reminderActionsProvider = Provider<ReminderActions>(ReminderActions.new);

/// All reminders of the active account's instance. Invalidate after every change.
final remindersProvider = FutureProvider.autoDispose<List<Reminder>>((ref) {
  ref.watch(pushConnectionProvider);
  return ref.read(reminderActionsProvider).list();
});

/// Pending (enabled, still scheduled) one-time/recurring custom reminders attached to document [id].
final documentRemindersProvider = FutureProvider.autoDispose
    .family<List<Reminder>, int>((ref, id) async {
      // The chip is cosmetic: errors and "not paired" simply show nothing.
      if (await ref.watch(pushConnectionProvider.future) == null) {
        return const [];
      }
      try {
        final all = await ref.watch(remindersProvider.future);
        return [
          for (final r in all)
            if (r.isCustom && r.docId == id && r.enabled && r.nextRunAt != null)
              r,
        ];
      } catch (_) {
        return const [];
      }
    });
