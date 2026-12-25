import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/features/push/hosted/hosted_push_client.dart';
import 'package:paperdeck/features/reminders/hosted_occurrences.dart';
import 'package:paperdeck/features/reminders/reminder_model.dart';

Reminder rule(String kind, Map<String, dynamic> config, {String id = '1', Map<String, dynamic>? conditions, int? repeat}) =>
    Reminder.fromJson({
      'id': id,
      'kind': kind,
      'config': {'tz': 'Europe/Vienna', ...config},
      'conditions': conditions,
      'repeat_hours': repeat,
    });

Document doc(int id, {String? due, List<int> tags = const [], String? added}) => Document.fromJson({
  'id': id,
  'title': 'T',
  'tags': tags,
  'added': ?added,
  'custom_fields': [
    if (due != null) {'field': 5, 'value': due},
  ],
});

final date = rule('custom_field_date', {'field_id': 5, 'offset_days': 7, 'direction': 'before', 'time': '08:00'});

List<String> show(List<Occurrence> list) => [for (final o in list) '${o.key} ${o.fireAt.toIso8601String()}'];

void main() {
  final now = DateTime.utc(2026, 12, 25, 12);

  test('date rules: offset, local time and stable key', () {
    final docs = [doc(345, due: '2027-01-31'), doc(2), doc(3, due: '2028-01-01')];
    final first = ruleOccurrences(date, docs, now);
    // 08:00 in Vienna is 07:00 UTC in winter.
    expect(show(first), ['r1:doc345:2027-01-31 2027-01-24T07:00:00.000Z']);
    expect(show(ruleOccurrences(date, docs, now.add(const Duration(days: 3)))), show(first));
    expect(RegExp(r'^[A-Za-z0-9:._-]{1,120}$').hasMatch(first.single.key), isTrue);
  });

  test('wall-clock time is kept across a DST change', () {
    final daily = rule('custom', {
      'recurrence': {'freq': 'daily', 'time': '08:00'},
    });
    final list = ruleOccurrences(daily, const [], DateTime.utc(2027, 3, 26, 12), horizon: const Duration(days: 3));
    expect(show(list), [
      'r1:2027-03-27 2027-03-27T07:00:00.000Z',
      'r1:2027-03-28 2027-03-28T06:00:00.000Z',
      'r1:2027-03-29 2027-03-29T06:00:00.000Z',
    ]);
  });

  test('other time zones', () {
    final r = rule('custom', {'tz': 'America/New_York', 'at': '2027-01-02T23:30:00', 'doc_id': 4});
    expect(show(ruleOccurrences(r, const [], now)), ['r1:doc4:2027-01-02T2330 2027-01-03T04:30:00.000Z']);
  });

  test('monthly and yearly reminders clamp to the end of the month', () {
    final monthly = rule('custom', {
      'recurrence': {'freq': 'monthly', 'day': 31, 'time': '08:00'},
    });
    expect(
      [for (final o in ruleOccurrences(monthly, const [], DateTime.utc(2027, 1, 15))) o.key],
      ['r1:2027-01-31', 'r1:2027-02-28'],
    );
    final yearly = rule('custom', {
      'recurrence': {'freq': 'yearly', 'month': 2, 'day': 29, 'time': '08:00'},
    });
    expect(ruleOccurrences(yearly, const [], DateTime.utc(2027, 2, 1)).single.key, 'r1:2027-02-28');
    expect(ruleOccurrences(yearly, const [], DateTime.utc(2028, 2, 1)).single.key, 'r1:2028-02-29');
  });

  test('weekly uses 0 = Monday', () {
    final weekly = rule('custom', {
      'recurrence': {'freq': 'weekly', 'weekday': 0, 'time': '09:15'},
    });
    final list = ruleOccurrences(weekly, const [], now, horizon: const Duration(days: 14));
    expect([for (final o in list) o.key], ['r1:2026-12-28', 'r1:2027-01-04']);
  });

  test('past one-time and disabled rules have no occurrences', () {
    expect(ruleOccurrences(rule('custom', {'at': '2026-01-01T08:00:00'}), const [], now), isEmpty);
    final off = Reminder.fromJson({'id': '1', 'kind': 'custom', 'enabled': false, 'config': {'at': '2027-01-01T08:00:00'}});
    expect(ruleOccurrences(off, const [], now), isEmpty);
  });

  test('a rule that is already due fires at the next time of day, but not after the due date', () {
    final soon = [doc(1, due: '2026-12-28'), doc(2, due: '2026-12-25'), doc(3, due: '2026-12-20')];
    // 13:00 in Vienna: today's 08:00 has passed, so tomorrow; the document due today is too late for that.
    expect(show(ruleOccurrences(date, soon, now)), ['r1:doc1:2026-12-28 2026-12-26T07:00:00.000Z']);
  });

  test('overdue starts the day after the due date plus the offset', () {
    final after = rule('custom_field_date', {'field_id': 5, 'offset_days': 1, 'direction': 'after', 'time': '08:00'});
    final list = ruleOccurrences(after, [doc(1, due: '2026-12-31')], now);
    expect(show(list), ['r1:doc1:2026-12-31 2027-01-02T07:00:00.000Z']);
    expect(ruleOccurrences(after, [doc(1, due: '2025-01-01')], now), isEmpty);
  });

  test('repeat_hours numbers the repetitions until the due date', () {
    final repeating = rule('custom_field_date', {'field_id': 5, 'offset_days': 2, 'time': '08:00'}, repeat: 24);
    final list = ruleOccurrences(repeating, [doc(1, due: '2027-01-10')], now);
    expect([for (final o in list) o.key], [
      'r1:doc1:2027-01-10:0',
      'r1:doc1:2027-01-10:1',
      'r1:doc1:2027-01-10:2',
    ]);
    final later = ruleOccurrences(repeating, [doc(1, due: '2027-01-10')], DateTime.utc(2027, 1, 9, 12));
    expect([for (final o in later) o.key], ['r1:doc1:2027-01-10:2']);
  });

  test('conditions filter documents', () {
    final filtered = rule(
      'custom_field_date',
      {'field_id': 5, 'offset_days': 0, 'time': '08:00'},
      conditions: {
        'kind': 'group',
        'op': 'and',
        'children': [
          {'kind': 'tags', 'mode': 'any', 'ids': [9]},
        ],
      },
    );
    final docs = [doc(1, due: '2027-01-01'), doc(2, due: '2027-01-01', tags: [9])];
    expect([for (final o in ruleOccurrences(filtered, docs, now)) o.docId], [2]);
  });

  test('inbox rules fire once the document has been there long enough', () {
    final inbox = rule('inbox_age', {'days': 7, 'time': '08:00'});
    final list = ruleOccurrences(inbox, [doc(1, added: '2026-12-24T10:00:00Z'), doc(2, added: '2026-01-01T10:00:00Z')], now);
    expect(show(list), [
      'r1:doc1:inbox:2027-01-01 2027-01-01T07:00:00.000Z',
      'r1:doc2:inbox:2026-01-09 2026-12-26T07:00:00.000Z',
    ]);
  });

  test('due date range covers the horizon', () {
    expect(dueDateRange(date, now), (from: '2026-12-25', to: '2027-03-02'));
  });

  group('plan', () {
    final late = [doc(1, due: '2027-01-02')];
    ({List<HostedReminder> reminders, ReminderPlan plan}) plan(
      DateTime at,
      ReminderPlan previous, [
      List<HostedReminder> remote = const [],
    ]) => planReminders(
      occurrences: ruleOccurrences(date, late, at),
      previous: previous,
      remote: remote,
      activeRuleIds: {'1'},
      now: at,
    );

    test('a late reminder is not scheduled again after its planned time', () {
      final first = plan(now, {});
      expect(first.reminders.single.fireAt, DateTime.utc(2026, 12, 26, 7));
      // Still before the planned time: unchanged.
      final same = plan(now.add(const Duration(hours: 2)), first.plan);
      expect(same.reminders.single.fireAt, first.reminders.single.fireAt);
      // Fired, and purged by the relay eight days later.
      expect(plan(DateTime.utc(2027, 1, 1, 12), first.plan).reminders, isEmpty);
    });

    test('a pending entry postponed by quiet hours is kept', () {
      final first = plan(now, {});
      final key = first.reminders.single.key;
      final postponed = HostedReminder(key: key, fireAt: DateTime.utc(2026, 12, 26, 9), docId: 1);
      final kept = plan(DateTime.utc(2026, 12, 26, 8), first.plan, [postponed]);
      expect(kept.reminders.single.fireAt, postponed.fireAt);
      final fired = HostedReminder(key: key, fireAt: postponed.fireAt, firedAt: postponed.fireAt);
      expect(plan(DateTime.utc(2026, 12, 26, 10), first.plan, [fired]).reminders, isEmpty);
    });

    test('an edited time replaces the pending entry', () {
      final first = plan(now, {});
      final key = first.reminders.single.key;
      final edited = rule('custom_field_date', {'field_id': 5, 'offset_days': 7, 'time': '18:00'});
      final at = DateTime.utc(2026, 12, 26, 8);
      final result = planReminders(
        occurrences: ruleOccurrences(edited, late, at),
        previous: first.plan,
        remote: [HostedReminder(key: key, fireAt: first.reminders.single.fireAt, docId: 1)],
        activeRuleIds: {'1'},
        now: at,
      );
      expect(result.reminders.single.fireAt, DateTime.utc(2026, 12, 26, 17));
    });

    test('at most 200 reminders, soonest first', () {
      final many = [for (var i = 1; i <= 250; i++) doc(i, due: '2027-01-31')];
      final result = planReminders(
        occurrences: ruleOccurrences(date, many, now),
        previous: {},
        remote: const [],
        activeRuleIds: {'1'},
        now: now,
      );
      expect(result.reminders, hasLength(200));
      expect(result.plan, hasLength(250));
    });
  });

  test('keys can be read back for the notification text', () {
    final k = ReminderKey.parse('r12:doc345:2027-01-31')!;
    expect((k.ruleId, k.docId, k.date), ('12', 345, DateTime(2027, 1, 31)));
    expect(ReminderKey.parse('r3:doc4:inbox:2027-01-01:2')!.docId, 4);
    expect(ReminderKey.parse('r3:2027-01-01')!.docId, isNull);
    expect(ReminderKey.parse('other'), isNull);
  });
}
