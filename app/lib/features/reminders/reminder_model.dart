import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../push/push_rules.dart';
import '../push/push_server_client.dart';

/// A reminder as returned by the push server (`ReminderOut`).
class Reminder {
  const Reminder({
    required this.id,
    required this.name,
    required this.instanceId,
    required this.kind,
    required this.config,
    required this.conditions,
    required this.priority,
    required this.repeatHours,
    required this.enabled,
    required this.lastFiredAt,
    required this.nextRunAt,
    required this.lastError,
  });

  factory Reminder.fromJson(Json j) => Reminder(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    instanceId: j['instance_id'] as String? ?? '',
    kind: j['kind'] as String? ?? 'custom',
    config: Map<String, dynamic>.from(j['config'] as Map? ?? const {}),
    conditions: j['conditions'] is Map
        ? Map<String, dynamic>.from(j['conditions'] as Map)
        : null,
    priority: j['priority'] as String? ?? 'default',
    repeatHours: (j['repeat_hours'] as num?)?.toInt(),
    enabled: j['enabled'] != false,
    lastFiredAt: _date(j['last_fired_at']),
    nextRunAt: _date(j['next_run_at']),
    lastError: j['last_error'] as String?,
  );

  final String id, name, instanceId, kind, priority;
  final Json config;
  final Json? conditions;
  final int? repeatHours;
  final bool enabled;
  final DateTime? lastFiredAt, nextRunAt;
  final String? lastError;

  int? get docId => (config['doc_id'] as num?)?.toInt();
  int? get fieldId => (config['field_id'] as num?)?.toInt();
  bool get isCustom => kind == 'custom';
  String get eventType => config['event_type'] as String? ?? 'reminder';

  /// Server timestamps carry no offset when SQLite drops it; they are always UTC.
  static DateTime? _date(Object? v) {
    if (v is! String) return null;
    final hasZone = RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(v);
    return DateTime.tryParse(hasZone ? v : '${v}Z')?.toLocal();
  }
}

/// Presets of the editor; each maps onto a server `kind` + event type.
enum ReminderPreset {
  invoiceDue,
  invoiceOverdue,
  contractExpiring,
  noticePeriod,
  inboxAge,
  custom;

  String get kind => switch (this) {
    inboxAge => 'inbox_age',
    custom => 'custom',
    _ => 'custom_field_date',
  };

  bool get usesField => kind == 'custom_field_date';
  String get direction => this == invoiceOverdue ? 'after' : 'before';

  String get eventType => switch (this) {
    invoiceDue => 'invoice_due',
    invoiceOverdue => 'invoice_overdue',
    contractExpiring => 'contract_expiring',
    noticePeriod => 'notice_period',
    inboxAge => 'inbox_stale',
    custom => 'reminder',
  };

  /// Default "days before/after" (date presets) or inbox age in days.
  int get defaultDays => switch (this) {
    invoiceDue => 3,
    invoiceOverdue => 1,
    contractExpiring => 30,
    noticePeriod => 14,
    inboxAge => 7,
    custom => 0,
  };

  static ReminderPreset of(Reminder r) {
    if (r.kind == 'inbox_age') return inboxAge;
    if (r.kind == 'custom') return custom;
    return switch (r.eventType) {
      'invoice_due' => invoiceDue,
      'invoice_overdue' => invoiceOverdue,
      'contract_expiring' => contractExpiring,
      'notice_period' => noticePeriod,
      _ => r.config['direction'] == 'after' ? invoiceOverdue : invoiceDue,
    };
  }
}

enum ReminderFrequency { daily, weekly, monthly, yearly }

const reminderPriorities = ['low', 'default', 'high', 'urgent'];

/// Editable state of one reminder; produces the exact JSON the server expects.
class ReminderDraft {
  ReminderDraft({
    required this.preset,
    required this.name,
    required this.tz,
    this.time = '08:00',
    this.priority = 'default',
    this.repeatHours,
    this.fieldId,
    int? days,
    this.oneTime = true,
    this.at,
    this.frequency = ReminderFrequency.daily,
    this.weekday = 0,
    this.day = 1,
    this.month = 1,
    this.docId,
    this.filters = const RuleFilters(),
    this.enabled = true,
    this.eventType,
    this.direction,
    this.extra = const {},
  }) : days = days ?? preset.defaultDays;

  /// Seeds an editor for a new reminder of [preset].
  factory ReminderDraft.create(
    ReminderPreset preset, {
    required String name,
    required String tz,
  }) => ReminderDraft(preset: preset, name: name, tz: tz);

  /// Seeds the editor from a stored reminder. Unknown config keys are kept (a PATCH replaces the whole config).
  factory ReminderDraft.from(Reminder r) {
    final c = r.config;
    final rec = c['recurrence'] is Map
        ? Map<String, dynamic>.from(c['recurrence'] as Map)
        : null;
    final at = c['at'] is String ? DateTime.tryParse(c['at'] as String) : null;
    final draft = ReminderDraft(
      preset: ReminderPreset.of(r),
      name: r.name,
      tz: c['tz'] as String? ?? 'UTC',
      time: (rec?['time'] ?? c['time'] ?? '08:00') as String,
      priority: r.priority,
      repeatHours: r.repeatHours,
      fieldId: r.fieldId,
      days: ((c['offset_days'] ?? c['days']) as num?)?.toInt(),
      oneTime: rec == null,
      at: at,
      frequency:
          ReminderFrequency.values
              .where((f) => f.name == rec?['freq'])
              .firstOrNull ??
          ReminderFrequency.daily,
      weekday: (rec?['weekday'] as num?)?.toInt() ?? 0,
      day: (rec?['day'] as num?)?.toInt() ?? 1,
      month: (rec?['month'] as num?)?.toInt() ?? 1,
      docId: r.docId,
      filters: RuleFilters.parse(r.conditions) ?? const RuleFilters(),
      enabled: r.enabled,
      eventType: r.eventType,
      direction: c['direction'] as String?,
      extra: c,
    );
    draft.conditionsEditable = RuleFilters.parse(r.conditions) != null;
    return draft;
  }

  ReminderPreset preset;
  String name, tz, time, priority;
  int? repeatHours, fieldId, docId;
  int days;
  bool oneTime, enabled;

  /// Local wall-clock time of a one-time custom reminder (no zone; interpreted in [tz] by the server).
  DateTime? at;
  ReminderFrequency frequency;
  int weekday, day, month;
  RuleFilters filters;
  String? eventType, direction;

  /// Keys of a stored config this editor does not edit (e.g. `lookback_days`).
  final Json extra;

  bool get isCustom => preset == ReminderPreset.custom;

  /// Whether the stored conditions can be edited here; advanced trees are left untouched.
  bool conditionsEditable = true;

  Json config() {
    final base = {...extra}
      ..remove('at')
      ..remove('recurrence')
      ..remove('time');
    switch (preset.kind) {
      case 'custom_field_date':
        return {
          ...base,
          'field_id': fieldId,
          'offset_days': days,
          'direction': direction ?? preset.direction,
          'event_type': eventType ?? preset.eventType,
          'time': time,
          'tz': tz,
        };
      case 'inbox_age':
        return {...base, 'days': days, 'time': time, 'tz': tz};
      default:
        return {
          ...base,
          'tz': tz,
          'doc_id': ?docId,
          if (oneTime)
            'at': localIso(at!)
          else
            'recurrence': {
              'freq': frequency.name,
              'time': time,
              if (frequency == ReminderFrequency.weekly) 'weekday': weekday,
              if (frequency == ReminderFrequency.monthly ||
                  frequency == ReminderFrequency.yearly)
                'day': day,
              if (frequency == ReminderFrequency.yearly) 'month': month,
            },
        };
    }
  }

  Json? conditions() => isCustom ? null : filters.toTree();

  /// Body of `POST /reminders`.
  Json toCreate(String instanceId) => {
    'name': name.trim(),
    'instance_id': instanceId,
    'kind': preset.kind,
    'config': config(),
    'conditions': ?conditions(),
    'priority': priority,
    if (!isCustom && repeatHours != null) 'repeat_hours': repeatHours,
    'enabled': enabled,
  };

  /// Body of `PATCH /reminders/{id}`. The config is replaced as a whole; `repeat_hours`/`conditions` are sent
  /// explicitly so that clearing them takes effect.
  Json toPatch() => {
    'name': name.trim(),
    'config': config(),
    if (!isCustom && conditionsEditable) 'conditions': conditions(),
    'priority': priority,
    if (!isCustom) 'repeat_hours': repeatHours,
    'enabled': enabled,
  };
}

String _two(int v) => v.toString().padLeft(2, '0');

/// Local ISO date-time without offset, as expected for `config.at`.
String localIso(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${_two(t.month)}-${_two(t.day)}T${_two(t.hour)}:${_two(t.minute)}:00';

String formatHhmm(int hour, int minute) => '${_two(hour)}:${_two(minute)}';

/// Quick choices of the "remind me" sheet.
enum QuickChoice { tomorrow, inThreeDays, inOneWeek, inOneMonth }

/// Wall-clock 08:00 in the zone of [now]. Calendar arithmetic (not `Duration`) keeps 08:00 across a DST change and
/// clamps the day at the end of a shorter month (31 Jan + 1 month = 28/29 Feb).
tz.TZDateTime quickReminderTime(QuickChoice choice, tz.TZDateTime now) {
  tz.TZDateTime at(int y, int m, int d) =>
      tz.TZDateTime(now.location, y, m, d, 8);
  switch (choice) {
    case QuickChoice.tomorrow:
      return at(now.year, now.month, now.day + 1);
    case QuickChoice.inThreeDays:
      return at(now.year, now.month, now.day + 3);
    case QuickChoice.inOneWeek:
      return at(now.year, now.month, now.day + 7);
    case QuickChoice.inOneMonth:
      final target = DateTime.utc(now.year, now.month + 1, 1);
      final last = DateTime.utc(target.year, target.month + 1, 0).day;
      return at(target.year, target.month, now.day > last ? last : now.day);
  }
}

/// Name of a reminder created for a document, capped at the server's 100 characters.
String documentReminderName(String prefix, String title) {
  final name = '$prefix$title';
  if (name.length <= 100) return name;
  return '${name.substring(0, 99).trimRight()}…';
}

// ---------------------------------------------------------------- time zone

bool _zonesReady = false;
void _ensureZones() {
  if (_zonesReady) return;
  tzdata.initializeTimeZones();
  _zonesReady = true;
}

/// Zones tried first when several IANA zones share the device's offsets (all of them schedule identically).
const _preferredZones = [
  'Europe/Vienna',
  'Europe/Berlin',
  'Europe/Zurich',
  'Europe/Paris',
  'Europe/Rome',
  'Europe/Madrid',
  'Europe/Amsterdam',
  'Europe/London',
  'Europe/Dublin',
  'Europe/Lisbon',
  'Europe/Warsaw',
  'Europe/Prague',
  'Europe/Athens',
  'Europe/Helsinki',
  'Europe/Istanbul',
  'Europe/Moscow',
  'America/New_York',
  'America/Chicago',
  'America/Denver',
  'America/Los_Angeles',
  'America/Toronto',
  'America/Sao_Paulo',
  'Asia/Dubai',
  'Asia/Kolkata',
  'Asia/Shanghai',
  'Asia/Tokyo',
  'Australia/Sydney',
  'Pacific/Auckland',
  'UTC',
];

/// Whether [name] is a known IANA zone.
bool isKnownTimeZone(String name) {
  _ensureZones();
  return tz.timeZoneDatabase.locations.containsKey(name);
}

/// The Dart VM exposes only the offset and an abbreviation of the device zone, not its IANA name, and no
/// time-zone plugin is a dependency. The zone is therefore the preferred IANA zone whose UTC offsets in January
/// and July of this year equal the device's; the editor lets the user change it.
String deviceTimeZone([DateTime? now]) {
  _ensureZones();
  final year = (now ?? DateTime.now()).year;
  final winter = DateTime(year, 1, 1, 12), summer = DateTime(year, 7, 1, 12);
  bool matches(tz.Location l) =>
      tz.TZDateTime.from(winter, l).timeZoneOffset == winter.timeZoneOffset &&
      tz.TZDateTime.from(summer, l).timeZoneOffset == summer.timeZoneOffset;
  for (final name in _preferredZones) {
    final location = tz.timeZoneDatabase.locations[name];
    if (location != null && matches(location)) return name;
  }
  final all = tz.timeZoneDatabase.locations.entries.where(
    (e) => !e.key.startsWith('Etc/'),
  );
  final names = [
    for (final e in all)
      if (matches(e.value)) e.key,
  ]..sort();
  return names.firstOrNull ?? 'UTC';
}

/// "Now" in the zone [name] (falls back to UTC for unknown names).
tz.TZDateTime nowIn(String name, [DateTime? now]) {
  _ensureZones();
  final location = tz.timeZoneDatabase.locations[name] ?? tz.UTC;
  return now == null
      ? tz.TZDateTime.now(location)
      : tz.TZDateTime.from(now, location);
}
