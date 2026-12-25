import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/session.dart';
import '../notifications/notifications_providers.dart';
import '../push/hosted/hosted_manager.dart';
import '../push/hosted/hosted_store.dart';
import '../push/push_server_client.dart';
import '../push/push_server_store.dart';
import 'hosted_occurrences.dart';
import 'hosted_reminder_sync.dart';
import 'reminder_model.dart';

/// Where the reminders of the active account live.
enum ReminderBackend {
  none,

  /// The paired self-hosted push server computes and fires them.
  server,

  /// "Paperdeck Push": rules stay on the device, the relay only gets fire times.
  hosted,
}

final reminderBackendProvider = FutureProvider<ReminderBackend>((ref) async {
  if (await ref.watch(hostedAccountProvider.future) != null) return ReminderBackend.hosted;
  return await ref.watch(pushConnectionProvider.future) == null ? ReminderBackend.none : ReminderBackend.server;
});

/// Reminder calls for the active account: local rules in hosted mode, else the paired push server.
class ReminderActions {
  ReminderActions(this._ref);
  final Ref _ref;

  Future<HostedAccount?> _hosted() => _ref.read(hostedAccountProvider.future);
  String get _accountId => _ref.read(activeAccountProvider).id;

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

  /// Reminders of the active Paperless instance, soonest first (disabled and finished ones last).
  Future<List<Reminder>> list() async {
    final mine = await _hosted() != null
        ? await _localList()
        : await _with((api, c) async {
            final all = [
              for (final j in await api.listReminders()) Reminder.fromJson(j),
            ];
            return all.where((r) => r.instanceId == c.instanceId).toList();
          });
    mine.sort((a, b) {
      if (a.enabled != b.enabled) return a.enabled ? -1 : 1;
      final x = a.nextRunAt, y = b.nextRunAt;
      if (x == null || y == null) {
        return x == y ? a.name.compareTo(b.name) : (x == null ? 1 : -1);
      }
      return x.compareTo(y);
    });
    return mine;
  }

  Future<Reminder> create(ReminderDraft draft) async {
    final hosted = await _hosted();
    if (hosted != null) {
      return _saveLocal(draft.toCreate(hosted.instanceId));
    }
    return _with(
      (api, c) async => Reminder.fromJson(
        await api.createReminder(draft.toCreate(c.instanceId!)),
      ),
    );
  }

  Future<Reminder> update(String id, ReminderDraft draft) async {
    if (await _hosted() != null) return _patchLocal(id, draft.toPatch());
    return _with(
      (api, _) async =>
          Reminder.fromJson(await api.patchReminder(id, draft.toPatch())),
    );
  }

  Future<void> setEnabled(String id, bool enabled) async {
    if (await _hosted() != null) {
      await _patchLocal(id, {'enabled': enabled});
    } else {
      await _with((api, _) => api.patchReminder(id, {'enabled': enabled}));
    }
  }

  Future<void> delete(String id) async {
    if (await _hosted() == null) {
      return _with((api, _) => api.deleteReminder(id));
    }
    await _ref.read(cacheDbProvider).deleteReminderRule(_accountId, id);
    await _ref.read(hostedReminderSyncProvider).syncQuietly(_accountId);
  }

  // ------------------------------------------------------------ hosted mode

  Future<List<Reminder>> _localList() async {
    final db = _ref.read(cacheDbProvider);
    final rules = await db.reminderRules(_accountId);
    final plan = await db.reminderPlan(_accountId);
    final now = _ref.read(hostedClockProvider)();
    return [
      for (final j in rules)
        Reminder.fromJson({...j, 'next_run_at': _nextRun(Reminder.fromJson(j), plan, now)?.toIso8601String()}),
    ];
  }

  /// One-time and recurring reminders follow from the rule; document rules from what was last planned.
  DateTime? _nextRun(Reminder rule, ReminderPlan plan, DateTime now) {
    if (!rule.enabled) return null;
    final times = rule.isCustom
        ? ruleOccurrences(rule, const [], now, horizon: const Duration(days: 3660)).map((o) => o.fireAt)
        : [
            for (final e in plan.entries)
              if (e.key.startsWith('r${rule.id}:') && !e.value.fireAt.isBefore(now)) e.value.fireAt,
          ];
    return times.fold<DateTime?>(null, (best, t) => best == null || t.isBefore(best) ? t : best);
  }

  Future<Reminder> _saveLocal(Map<String, dynamic> rule, {String? id}) async {
    final db = _ref.read(cacheDbProvider);
    final saved = await db.putReminderRule(_accountId, rule, id: id);
    // Saved locally either way; the next app start or sync sends it if the relay is unreachable now.
    await _ref.read(hostedReminderSyncProvider).syncQuietly(_accountId);
    return Reminder.fromJson({...rule, 'id': saved});
  }

  Future<Reminder> _patchLocal(String id, Map<String, dynamic> patch) async {
    final rules = await _ref.read(cacheDbProvider).reminderRules(_accountId);
    final rule = rules.firstWhere((r) => r['id'] == id);
    return _saveLocal({...rule, ...patch}, id: id);
  }
}

final reminderActionsProvider = Provider<ReminderActions>(ReminderActions.new);

/// All reminders of the active account's instance. Invalidate after every change.
final remindersProvider = FutureProvider.autoDispose<List<Reminder>>((ref) {
  ref.watch(reminderBackendProvider);
  return ref.read(reminderActionsProvider).list();
});

/// Pending (enabled, still scheduled) one-time/recurring custom reminders attached to document [id].
final documentRemindersProvider = FutureProvider.autoDispose
    .family<List<Reminder>, int>((ref, id) async {
      // The chip is cosmetic: errors and "not paired" simply show nothing.
      if (await ref.watch(reminderBackendProvider.future) == ReminderBackend.none) {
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
