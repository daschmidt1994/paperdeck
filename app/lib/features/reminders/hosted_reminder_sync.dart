import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../push/hosted/hosted_config.dart';
import '../push/hosted/hosted_manager.dart';
import 'hosted_occurrences.dart';
import 'reminder_model.dart';

final hostedClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// Computes the reminders of an account on the device and replaces the relay's set.
/// Rules and document data never leave the device; only keys, times and document numbers are sent.
class HostedReminderSync {
  HostedReminderSync(this._ref);
  final Ref _ref;
  Future<void> _queue = Future.value();

  /// Runs after any sync already in progress. Throws on failure.
  Future<void> sync(String accountId) {
    final run = _queue.then((_) => _sync(accountId));
    _queue = run.catchError((_) {});
    return run;
  }

  /// For background triggers: an offline or failed run is repeated by the next trigger.
  Future<void> syncQuietly(String accountId) async {
    try {
      await sync(accountId);
    } catch (_) {
      return;
    }
  }

  Future<void> syncAll() async {
    if (!_ref.read(hostedConfigProvider).available) return;
    for (final id in (await _ref.read(hostedStoreProvider).accounts()).keys) {
      await syncQuietly(id);
    }
  }

  Future<void> _sync(String accountId) async {
    if (!_ref.read(hostedConfigProvider).available) return;
    final store = _ref.read(hostedStoreProvider);
    final hosted = await store.account(accountId);
    final installation = await store.installation();
    final account = (await _ref.read(accountStoreProvider).accounts()).where((a) => a.id == accountId).firstOrNull;
    if (hosted == null || installation == null || account == null) return;
    final db = _ref.read(cacheDbProvider);
    final rules = [
      for (final j in await db.reminderRules(accountId)) Reminder.fromJson(j),
    ].where((r) => r.enabled).toList();
    final now = _ref.read(hostedClockProvider)();

    final occurrences = <Occurrence>[];
    if (rules.isNotEmpty) {
      final client = await _ref.read(accountClientProvider)(account);
      if (client == null) return;
      try {
        for (final rule in rules) {
          occurrences.addAll(ruleOccurrences(rule, await _documents(client, rule, now), now));
        }
      } finally {
        client.close();
      }
    }

    final api = _ref.read(hostedClientFactoryProvider)(installation.credentials);
    try {
      final planned = planReminders(
        occurrences: occurrences,
        previous: await db.reminderPlan(accountId),
        remote: await api.reminders(hosted.instanceId),
        activeRuleIds: {for (final r in rules) r.id},
        now: now,
      );
      await api.putReminders(hosted.instanceId, planned.reminders);
      await db.saveReminderPlan(accountId, planned.plan, pruneBefore: now.toUtc().subtract(const Duration(days: 400)));
    } finally {
      api.close();
    }
  }

  Future<List<Document>> _documents(PaperlessClient client, Reminder rule, DateTime now) async {
    try {
      switch (rule.kind) {
        case 'inbox_age':
          return await client.reminderDocuments({'is_in_inbox': 'true'});
        case 'custom_field_date':
          final range = dueDateRange(rule, now);
          return await client.reminderDocuments({
            'custom_field_query': jsonEncode([
              rule.fieldId,
              'range',
              [range.from, range.to],
            ]),
          });
        default:
          return const [];
      }
    } on ApiException catch (e) {
      // E.g. the date field was deleted: this rule has no occurrences, the others still sync.
      if (e.kind == ApiErrorKind.validation) return const [];
      rethrow;
    }
  }
}

final hostedReminderSyncProvider = Provider<HostedReminderSync>(HostedReminderSync.new);
