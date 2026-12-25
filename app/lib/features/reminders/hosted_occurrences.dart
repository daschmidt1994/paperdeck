/// Turns reminder rules into the concrete fire times the hosted relay needs (`docs/dev/hosted-push-api.md`
/// § Reminders). Pure functions; the rule semantics follow the self-hosted `push-server/app/reminders.py`.
library;

import 'package:timezone/timezone.dart' as tz;

import '../../core/api/models.dart';
import '../push/hosted/hosted_push_client.dart';
import '../push/push_rules.dart';
import 'reminder_model.dart';

/// How far ahead occurrences are synced.
const reminderHorizon = Duration(days: 60);

/// Server limit of pending reminders per installation and instance.
const maxHostedReminders = 200;

/// Overdue dates older than this are ignored (the self-hosted `lookback_days` default).
const _lookbackDays = 365;

class Occurrence {
  const Occurrence({required this.key, required this.ideal, required this.fireAt, this.docId});

  /// Stable: derived from the rule id, the document and the date only.
  final String key;

  /// When the rule says it should fire (UTC).
  final DateTime ideal;

  /// [ideal], or the next time of day when the rule was already due (UTC).
  final DateTime fireAt;
  final int? docId;
}

String _date(DateTime d) => d.toIso8601String().substring(0, 10);

({int hour, int minute}) _time(Object? v) {
  final parts = (v is String ? v : '08:00').split(':');
  return (hour: int.tryParse(parts.first) ?? 8, minute: int.tryParse(parts.elementAtOrNull(1) ?? '') ?? 0);
}

/// Calendar date in UTC, so that day arithmetic is free of DST.
DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

DateTime _clampDay(int year, int month, int day) {
  final last = DateTime.utc(year, month + 1, 0);
  return DateTime.utc(last.year, last.month, day > last.day ? last.day : day);
}

/// The range of due dates (inclusive) a `custom_field_date` rule needs documents for.
({String from, String to}) dueDateRange(Reminder rule, DateTime now, {Duration horizon = reminderHorizon}) {
  final today = _day(nowIn(rule.config['tz'] as String? ?? 'UTC', now));
  final offset = (rule.config['offset_days'] as num?)?.toInt() ?? 0;
  final after = rule.config['direction'] == 'after';
  return (
    from: _date(today.subtract(Duration(days: after ? _lookbackDays : 0))),
    to: _date(today.add(Duration(days: horizon.inDays + (after ? -offset : offset)))),
  );
}

bool _matches(Reminder rule, Document doc) {
  final f = RuleFilters.parse(rule.conditions) ?? const RuleFilters();
  return (f.tags.isEmpty || doc.tags.any(f.tags.contains)) &&
      (f.correspondents.isEmpty || f.correspondents.contains(doc.correspondent)) &&
      (f.documentTypes.isEmpty || f.documentTypes.contains(doc.documentType));
}

/// Occurrences of one enabled rule with `fireAt` in `[now, now + horizon]`. [documents] are the candidates of the
/// rule's kind (documents with the date field, or inbox documents); custom rules need none.
List<Occurrence> ruleOccurrences(
  Reminder rule,
  List<Document> documents,
  DateTime now, {
  Duration horizon = reminderHorizon,
}) {
  if (!rule.enabled) return const [];
  final location = nowIn(rule.config['tz'] as String? ?? 'UTC', now).location;
  final start = now.toUtc(), end = start.add(horizon);
  final today = _day(tz.TZDateTime.from(now, location));
  final result = <Occurrence>[];

  DateTime at(DateTime day, ({int hour, int minute}) t) =>
      tz.TZDateTime(location, day.year, day.month, day.day, t.hour, t.minute).toUtc();

  void add(String key, DateTime ideal, {DateTime? catchUp, int? docId}) {
    final fireAt = ideal.isBefore(start) ? catchUp : ideal;
    if (fireAt == null || fireAt.isAfter(end)) return;
    // A plain `DateTime` (not a `TZDateTime`) keeps stored and compared values uniform.
    DateTime plain(DateTime t) => DateTime.fromMillisecondsSinceEpoch(t.millisecondsSinceEpoch, isUtc: true);
    result.add(Occurrence(key: key, ideal: plain(ideal), fireAt: plain(fireAt), docId: docId));
  }

  final prefix = 'r${rule.id}';
  if (rule.kind == 'custom') {
    final doc = rule.docId;
    final base = doc == null ? prefix : '$prefix:doc$doc';
    final once = DateTime.tryParse(rule.config['at'] as String? ?? '');
    if (once != null) {
      final time = (hour: once.hour, minute: once.minute);
      final stamp = '${_two(once.hour)}${_two(once.minute)}';
      add('$base:${_date(once)}T$stamp', at(once, time), docId: doc);
      return result;
    }
    final rec = rule.config['recurrence'];
    if (rec is! Map) return result;
    final time = _time(rec['time']);
    final day = (rec['day'] as num?)?.toInt() ?? 1;
    for (var i = 0; result.length < maxHostedReminders; i++) {
      final DateTime date;
      switch (rec['freq']) {
        case 'weekly':
          date = today.add(Duration(days: i));
          // 0 = Monday, as in the editor.
          if (date.weekday - 1 != ((rec['weekday'] as num?)?.toInt() ?? 0)) {
            if (at(date, time).isAfter(end)) return result;
            continue;
          }
        case 'monthly':
          date = _clampDay(today.year, today.month + i, day);
        case 'yearly':
          date = _clampDay(today.year + i, (rec['month'] as num?)?.toInt() ?? 1, day);
        default:
          date = today.add(Duration(days: i));
      }
      final ideal = at(date, time);
      if (ideal.isAfter(end)) break;
      add('$base:${_date(date)}', ideal, docId: doc);
    }
    return result;
  }

  final time = _time(rule.config['time']);
  final todaySlot = at(today, time);
  final nextSlot = todaySlot.isBefore(start) ? at(today.add(const Duration(days: 1)), time) : todaySlot;
  final repeat = rule.repeatHours;

  /// The first fire, or with `repeat_hours` every following one until [last] (UTC).
  void series(String key, int docId, DateTime first, DateTime? catchUp, DateTime last) {
    if (repeat == null) {
      add(key, first, catchUp: catchUp, docId: docId);
      return;
    }
    final step = Duration(hours: repeat);
    var n = first.isBefore(start) ? (start.difference(first).inSeconds / step.inSeconds).ceil() : 0;
    for (var count = 0; count < maxHostedReminders; count++, n++) {
      final ideal = first.add(step * n);
      if (ideal.isAfter(end) || ideal.isAfter(last)) return;
      add('$key:$n', ideal, docId: docId);
    }
  }

  for (final doc in documents) {
    if (!_matches(rule, doc)) continue;
    if (rule.kind == 'inbox_age') {
      final added = doc.added;
      if (added == null) continue;
      final days = (rule.config['days'] as num?)?.toInt() ?? 7;
      final stale = tz.TZDateTime.from(added.add(Duration(days: days)), location);
      var date = _day(stale);
      if (at(date, time).isBefore(stale)) date = date.add(const Duration(days: 1));
      series('$prefix:doc${doc.id}:inbox:${_date(date)}', doc.id, at(date, time), nextSlot, end);
    } else {
      final value = doc.customFields.where((v) => v.field == rule.fieldId).firstOrNull?.value;
      final parsed = value is String ? DateTime.tryParse(value) : null;
      if (parsed == null) continue;
      final due = _day(parsed);
      final offset = (rule.config['offset_days'] as num?)?.toInt() ?? 0;
      final key = '$prefix:doc${doc.id}:${_date(due)}';
      if (rule.config['direction'] == 'after') {
        // "Overdue" starts the day after the due date plus the offset, like the self-hosted server.
        if (today.difference(due).inDays > _lookbackDays) continue;
        final first = at(due.add(Duration(days: offset + 1)), time);
        series(key, doc.id, first, nextSlot, at(due.add(const Duration(days: _lookbackDays)), time));
      } else {
        if (due.isBefore(today)) continue;
        final first = at(due.subtract(Duration(days: offset)), time);
        final last = at(due, time);
        series(key, doc.id, first, nextSlot.isAfter(last) ? null : nextSlot, last);
      }
    }
  }
  return result;
}

String _two(int v) => v.toString().padLeft(2, '0');

typedef ReminderPlan = Map<String, ({DateTime ideal, DateTime fireAt})>;

/// The set to `PUT` and the plan entries to remember.
///
/// * A key that was planned before keeps its fire time while its rule time is unchanged, so a reminder that was
///   already due is not scheduled again after the relay has purged the fired entry.
/// * Entries the relay still holds as pending although their time has come (quiet hours) are kept.
({List<HostedReminder> reminders, ReminderPlan plan}) planReminders({
  required List<Occurrence> occurrences,
  required ReminderPlan previous,
  required List<HostedReminder> remote,
  required Set<String> activeRuleIds,
  required DateTime now,
}) {
  final start = now.toUtc();
  final plan = <String, ({DateTime ideal, DateTime fireAt})>{};
  final reminders = <String, HostedReminder>{};
  for (final o in occurrences) {
    final stored = previous[o.key];
    final fireAt = o.ideal.isBefore(start) && stored != null && stored.ideal == o.ideal ? stored.fireAt : o.fireAt;
    plan[o.key] = (ideal: o.ideal, fireAt: fireAt);
    if (!fireAt.isBefore(start)) reminders[o.key] = HostedReminder(key: o.key, fireAt: fireAt, docId: o.docId);
  }
  for (final r in remote) {
    final stored = previous[r.key];
    // A newly computed time (edited rule) wins over what the relay still holds.
    if (reminders.containsKey(r.key)) continue;
    if (r.firedAt != null || stored == null || stored.fireAt.isAfter(start)) continue;
    if (start.difference(stored.fireAt) > const Duration(hours: 24)) continue;
    if (!activeRuleIds.contains(ReminderKey.parse(r.key)?.ruleId)) continue;
    reminders[r.key] = HostedReminder(key: r.key, fireAt: r.fireAt, docId: r.docId);
  }
  final sorted = reminders.values.toList()
    ..sort((a, b) {
      final time = a.fireAt.compareTo(b.fireAt);
      return time != 0 ? time : a.key.compareTo(b.key);
    });
  return (reminders: sorted.take(maxHostedReminders).toList(), plan: plan);
}

/// Parts of a reminder key, for building the notification text on the device.
class ReminderKey {
  const ReminderKey(this.ruleId, this.docId, this.date);
  final String ruleId;
  final int? docId;
  final DateTime? date;

  static ReminderKey? parse(String key) {
    final m = RegExp(r'^r(\d+)(?::doc(\d+))?(?::inbox)?(?::(\d{4}-\d\d-\d\d))?').firstMatch(key);
    if (m == null) return null;
    return ReminderKey(m[1]!, int.tryParse(m[2] ?? ''), DateTime.tryParse(m[3] ?? ''));
  }
}
