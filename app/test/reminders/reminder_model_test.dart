import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/features/push/push_rules.dart';
import 'package:paperdeck/features/reminders/document_reminder.dart';
import 'package:paperdeck/features/reminders/reminder_model.dart';
import 'package:timezone/timezone.dart' as tz;

const _tz = 'Europe/Vienna';

ReminderDraft _draft(ReminderPreset p, {String name = 'N'}) =>
    ReminderDraft.create(p, name: name, tz: _tz)..fieldId = 5;

void main() {
  isKnownTimeZone(_tz); // initialises the time-zone database
  group('preset → payload', () {
    test('invoice due', () {
      expect(
        _draft(
          ReminderPreset.invoiceDue,
          name: 'Rechnung fällig',
        ).toCreate('i1'),
        {
          'name': 'Rechnung fällig',
          'instance_id': 'i1',
          'kind': 'custom_field_date',
          'config': {
            'field_id': 5,
            'offset_days': 3,
            'direction': 'before',
            'event_type': 'invoice_due',
            'time': '08:00',
            'tz': _tz,
          },
          'priority': 'default',
          'enabled': true,
        },
      );
    });

    test('invoice overdue', () {
      expect(_draft(ReminderPreset.invoiceOverdue).toCreate('i1')['config'], {
        'field_id': 5,
        'offset_days': 1,
        'direction': 'after',
        'event_type': 'invoice_overdue',
        'time': '08:00',
        'tz': _tz,
      });
    });

    test('contract expiring (30 days) and notice period (14 days)', () {
      expect(_draft(ReminderPreset.contractExpiring).toCreate('i1')['config'], {
        'field_id': 5,
        'offset_days': 30,
        'direction': 'before',
        'event_type': 'contract_expiring',
        'time': '08:00',
        'tz': _tz,
      });
      expect(_draft(ReminderPreset.noticePeriod).toCreate('i1')['config'], {
        'field_id': 5,
        'offset_days': 14,
        'direction': 'before',
        'event_type': 'notice_period',
        'time': '08:00',
        'tz': _tz,
      });
    });

    test('inbox age with repeat and conditions', () {
      final d = _draft(ReminderPreset.inboxAge)
        ..priority = 'high'
        ..repeatHours = 24
        ..filters = const RuleFilters(tags: {3, 1}, documentTypes: {2});
      expect(d.toCreate('i1'), {
        'name': 'N',
        'instance_id': 'i1',
        'kind': 'inbox_age',
        'config': {'days': 7, 'time': '08:00', 'tz': _tz},
        'conditions': {
          'kind': 'group',
          'op': 'and',
          'children': [
            {
              'kind': 'tags',
              'mode': 'any',
              'ids': [1, 3],
            },
            {
              'kind': 'document_type',
              'ids': [2],
            },
          ],
        },
        'priority': 'high',
        'repeat_hours': 24,
        'enabled': true,
      });
    });

    test('custom one-time with document', () {
      final d =
          ReminderDraft.create(
              ReminderPreset.custom,
              name: 'Erinnerung: Miete',
              tz: _tz,
            )
            ..at = DateTime(2027, 1, 5, 8)
            ..docId = 42
            ..repeatHours = 6
            ..filters = const RuleFilters(tags: {1});
      expect(d.toCreate('i1'), {
        'name': 'Erinnerung: Miete',
        'instance_id': 'i1',
        'kind': 'custom',
        'config': {'tz': _tz, 'doc_id': 42, 'at': '2027-01-05T08:00:00'},
        'priority': 'default',
        'enabled': true,
      });
    });

    test('custom recurrence: weekly, monthly, yearly, daily', () {
      Map<String, dynamic> rec(ReminderFrequency f) =>
          (ReminderDraft.create(ReminderPreset.custom, name: 'x', tz: _tz)
                ..oneTime = false
                ..frequency = f
                ..weekday = 4
                ..day = 31
                ..month = 2
                ..time = '19:30')
              .config();
      expect(rec(ReminderFrequency.daily), {
        'tz': _tz,
        'recurrence': {'freq': 'daily', 'time': '19:30'},
      });
      expect((rec(ReminderFrequency.weekly)['recurrence'] as Map), {
        'freq': 'weekly',
        'time': '19:30',
        'weekday': 4,
      });
      expect((rec(ReminderFrequency.monthly)['recurrence'] as Map), {
        'freq': 'monthly',
        'time': '19:30',
        'day': 31,
      });
      expect((rec(ReminderFrequency.yearly)['recurrence'] as Map), {
        'freq': 'yearly',
        'time': '19:30',
        'day': 31,
        'month': 2,
      });
    });
  });

  group('editing a stored reminder', () {
    final stored = Reminder.fromJson({
      'id': 'r1',
      'name': 'Contract',
      'instance_id': 'i1',
      'kind': 'custom_field_date',
      'config': {
        'field_id': 9,
        'offset_days': 30,
        'direction': 'before',
        'event_type': 'contract_expiring',
        'time': '09:15',
        'tz': _tz,
        'lookback_days': 365,
      },
      'conditions': {'kind': 'group', 'op': 'or', 'children': []},
      'priority': 'low',
      'repeat_hours': 48,
      'enabled': true,
      'last_fired_at': null,
      'next_run_at': '2026-12-23T07:00:00',
      'last_error': null,
    });

    test(
      'round-trips the config, keeps unknown keys and advanced conditions',
      () {
        final d = ReminderDraft.from(stored);
        expect(d.preset, ReminderPreset.contractExpiring);
        expect(d.conditionsEditable, isFalse);
        d.days = 45;
        final patch = d.toPatch();
        expect(patch['config'], {
          'field_id': 9,
          'offset_days': 45,
          'direction': 'before',
          'event_type': 'contract_expiring',
          'time': '09:15',
          'tz': _tz,
          'lookback_days': 365,
        });
        expect(patch.containsKey('conditions'), isFalse);
        expect(patch['repeat_hours'], 48);
        expect(patch['priority'], 'low');
      },
    );

    test('server timestamps without offset are UTC', () {
      expect(stored.nextRunAt!.toUtc(), DateTime.utc(2026, 12, 23, 7));
    });
  });

  group('quick choices', () {
    final vienna = tz.getLocation(_tz);
    String at(QuickChoice c, tz.TZDateTime now) =>
        localIso(quickReminderTime(c, now));

    test('are 08:00 wall-clock', () {
      final now = tz.TZDateTime(vienna, 2026, 12, 22, 21, 30);
      expect(at(QuickChoice.tomorrow, now), '2026-12-23T08:00:00');
      expect(at(QuickChoice.inThreeDays, now), '2026-12-25T08:00:00');
      expect(at(QuickChoice.inOneWeek, now), '2026-12-29T08:00:00');
      expect(at(QuickChoice.inOneMonth, now), '2027-01-22T08:00:00');
    });

    test('stay at 08:00 across the spring DST change (29 Mar 2026)', () {
      final now = tz.TZDateTime(vienna, 2026, 3, 28, 22);
      final t = quickReminderTime(QuickChoice.tomorrow, now);
      expect((t.hour, t.timeZoneOffset.inHours), (8, 2));
      expect(
        t.difference(now),
        const Duration(hours: 9),
      ); // 10 h of wall clock, 1 h skipped
      final week = quickReminderTime(
        QuickChoice.inOneWeek,
        tz.TZDateTime(vienna, 2026, 3, 25, 12),
      );
      expect(localIso(week), '2026-04-01T08:00:00');
      expect(week.timeZoneOffset.inHours, 2);
    });

    test('stay at 08:00 across the autumn DST change (25 Oct 2026)', () {
      final t = quickReminderTime(
        QuickChoice.tomorrow,
        tz.TZDateTime(vienna, 2026, 10, 24, 22),
      );
      expect(
        (localIso(t), t.timeZoneOffset.inHours),
        ('2026-10-25T08:00:00', 1),
      );
    });

    test(
      'one month clamps at the end of a shorter month and rolls the year',
      () {
        expect(
          at(QuickChoice.inOneMonth, tz.TZDateTime(vienna, 2026, 1, 31, 10)),
          '2026-02-28T08:00:00',
        );
        expect(
          at(QuickChoice.inOneMonth, tz.TZDateTime(vienna, 2028, 1, 31, 10)),
          '2028-02-29T08:00:00',
        );
        expect(
          at(QuickChoice.inOneMonth, tz.TZDateTime(vienna, 2026, 3, 31, 10)),
          '2026-04-30T08:00:00',
        );
        expect(
          at(QuickChoice.inOneMonth, tz.TZDateTime(vienna, 2026, 12, 31, 10)),
          '2027-01-31T08:00:00',
        );
      },
    );

    test('days roll over month and year ends', () {
      expect(
        at(QuickChoice.tomorrow, tz.TZDateTime(vienna, 2026, 12, 31, 23)),
        '2027-01-01T08:00:00',
      );
      expect(
        at(QuickChoice.inThreeDays, tz.TZDateTime(vienna, 2026, 2, 27, 8)),
        '2026-03-02T08:00:00',
      );
    });
  });

  group('misc', () {
    test('document reminder names are capped at 100 characters', () {
      final name = documentReminderName('Erinnerung: ', 'x' * 200);
      expect(name.length, lessThanOrEqualTo(100));
      expect(name, startsWith('Erinnerung: xxx'));
      expect(
        documentReminderName('Erinnerung: ', 'Miete'),
        'Erinnerung: Miete',
      );
    });

    test('device zone is a known IANA zone', () {
      expect(isKnownTimeZone(deviceTimeZone()), isTrue);
      expect(isKnownTimeZone('Mars/Olympus'), isFalse);
    });

    test('dateCoverage finds an enabled "before" reminder for a date field of the document', () {
      Reminder reminder(Map<String, dynamic> config, {bool enabled = true}) =>
          Reminder.fromJson({
            'id': 'r',
            'name': 'r',
            'instance_id': 'i',
            'kind': 'custom_field_date',
            'config': config,
            'enabled': enabled,
          });
      final doc = Document.fromJson({
        'id': 1,
        'title': 'Invoice',
        'custom_fields': [
          {'field': 5, 'value': '2027-01-15'},
        ],
      });
      final now = DateTime(2026, 12, 22);
      final hit = dateCoverage(doc, [
        reminder({'field_id': 5, 'offset_days': 3, 'direction': 'before'}),
      ], now: now);
      expect((hit!.due, hit.daysBefore), (DateTime(2027, 1, 15), 3));
      expect(
        dateCoverage(doc, [
          reminder({'field_id': 5, 'offset_days': 3, 'direction': 'after'}),
        ], now: now),
        isNull,
      );
      expect(
        dateCoverage(doc, [
          reminder({'field_id': 6, 'offset_days': 3}),
        ], now: now),
        isNull,
      );
      expect(
        dateCoverage(doc, [
          reminder({'field_id': 5, 'offset_days': 3}, enabled: false),
        ], now: now),
        isNull,
      );
      expect(
        dateCoverage(doc, [
          reminder({'field_id': 5, 'offset_days': 3}),
        ], now: DateTime(2027, 2, 1)),
        isNull,
      );
    });
  });
}
