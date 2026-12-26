import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import '../push/push_rules.dart';
import 'reminder_labels.dart';
import 'reminder_model.dart';
import 'reminders_providers.dart';

/// Create or edit a reminder. Returns `true` through the navigator when something changed.
class ReminderEditor extends ConsumerStatefulWidget {
  const ReminderEditor({super.key, this.reminder});
  final Reminder? reminder;

  @override
  ConsumerState<ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends ConsumerState<ReminderEditor> {
  late final ReminderDraft draft;
  late final name = TextEditingController();
  late final days = TextEditingController();
  late final repeat = TextEditingController();
  late final zone = TextEditingController();
  bool repeating = false;
  bool saving = false;
  bool nameEdited = false;
  String? serverError;
  bool _seeded = false;

  bool get editing => widget.reminder != null;

  @override
  void initState() {
    super.initState();
    final r = widget.reminder;
    draft = r != null
        ? ReminderDraft.from(r)
        : ReminderDraft.create(
            ReminderPreset.invoiceDue,
            name: '',
            tz: deviceTimeZone(),
          );
    days.text = '${draft.days}';
    zone.text = draft.tz;
    repeating = draft.repeatHours != null;
    repeat.text = '${draft.repeatHours ?? 24}';
    nameEdited = editing;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The default name needs the localisations, which are not available in initState.
    if (!_seeded) {
      _seeded = true;
      name.text = editing ? draft.name : draft.preset.label(context);
    }
  }

  @override
  void dispose() {
    name.dispose();
    days.dispose();
    repeat.dispose();
    zone.dispose();
    super.dispose();
  }

  void choosePreset(ReminderPreset p) {
    setState(() {
      draft.preset = p;
      draft.days = p.defaultDays;
      draft.eventType = null;
      draft.direction = null;
      days.text = p.defaultDays == 0 ? '' : '${p.defaultDays}';
      if (!nameEdited) name.text = p.label(context);
      if (p == ReminderPreset.custom) {
        draft.at ??= _suggestAt();
      }
      serverError = null;
    });
  }

  DateTime _suggestAt() {
    final t = quickReminderTime(QuickChoice.tomorrow, nowIn(draft.tz));
    return DateTime(t.year, t.month, t.day, t.hour, t.minute);
  }

  // ---- validation

  int? get _days => int.tryParse(days.text.trim());
  bool get _daysValid {
    final v = _days;
    if (draft.isCustom) return true;
    return v != null &&
        v >= (draft.preset == ReminderPreset.inboxAge ? 1 : 0) &&
        v <= 3650;
  }

  bool get _repeatValid {
    if (!repeating || draft.isCustom) return true;
    final v = int.tryParse(repeat.text.trim());
    return v != null && v >= 1 && v <= 24 * 365;
  }

  bool get _zoneValid => isKnownTimeZone(zone.text.trim());

  bool get _atInPast {
    final at = draft.at;
    if (!draft.isCustom || !draft.oneTime || at == null || !_zoneValid) {
      return false;
    }
    final now = nowIn(zone.text.trim());
    return !at.isAfter(
      DateTime(now.year, now.month, now.day, now.hour, now.minute),
    );
  }

  bool get _valid =>
      name.text.trim().isNotEmpty &&
      _zoneValid &&
      _daysValid &&
      _repeatValid &&
      (!draft.preset.usesField || draft.fieldId != null) &&
      (!draft.isCustom || !draft.oneTime || (draft.at != null && !_atInPast));

  // ---- actions

  Future<void> save() async {
    setState(() {
      saving = true;
      serverError = null;
    });
    draft
      ..name = name.text.trim()
      ..tz = zone.text.trim()
      ..days = _days ?? draft.days
      ..repeatHours = repeating && !draft.isCustom
          ? int.parse(repeat.text.trim())
          : null;
    try {
      final actions = ref.read(reminderActionsProvider);
      if (editing) {
        await actions.update(widget.reminder!.id, draft);
      } else {
        await actions.create(draft);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = false);
      if (e is ApiException &&
          e.kind == ApiErrorKind.validation &&
          (e.message?.isNotEmpty ?? false)) {
        setState(() => serverError = e.message);
      } else {
        showErrorSnack(context, e);
      }
    }
  }

  Future<void> remove() async {
    final l = context.l10n;
    if (!await confirmDialog(
      context,
      title: l.remindersDeleteTitle,
      message: name.text,
      confirmLabel: l.actionDelete,
      destructive: true,
    )) {
      return;
    }
    try {
      await ref.read(reminderActionsProvider).delete(widget.reminder!.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> pickTime(String current, ValueChanged<String> assign) async {
    final parts = current.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.tryParse(parts[0]) ?? 8,
        minute: int.tryParse(parts.elementAtOrNull(1) ?? '') ?? 0,
      ),
    );
    if (picked != null && mounted) {
      setState(() => assign(formatHhmm(picked.hour, picked.minute)));
    }
  }

  Future<void> pickAt() async {
    final now = nowIn(zone.text.trim().isEmpty ? draft.tz : zone.text.trim());
    final today = DateTime(now.year, now.month, now.day);
    final start = draft.at ?? today.add(const Duration(days: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: start.isBefore(today) ? today : start,
      firstDate: today,
      lastDate: DateTime(today.year + 10),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: draft.at?.hour ?? 8,
        minute: draft.at?.minute ?? 0,
      ),
    );
    if (time == null || !mounted) return;
    setState(
      () => draft.at = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  // ---- UI

  Widget _tile(IconData icon, String title, String value, VoidCallback onTap) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(value),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      );

  Widget _filterTile(
    String title,
    Map<int, Label> labels,
    Set<int> value,
    void Function(Set<int>) assign,
  ) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(
        value.isEmpty
            ? context.l10n.remindersAny
            : value.map((i) => labels[i]?.name ?? '#$i').join(', '),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final result = await pickLabels(context, title, labels, value);
        if (result != null && mounted) setState(() => assign(result));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final locale = Localizations.localeOf(context).toString();
    final lookup = ref.watch(lookupProvider).value ?? const Lookup();
    final dateFields = [
      for (final f in lookup.customFields.values)
        if (f.dataType == CustomFieldType.date) f,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final preset = draft.preset;
    final unknownField =
        draft.fieldId != null && dateFields.every((f) => f.id != draft.fieldId);

    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? l.remindersEdit : l.remindersNew),
        actions: [
          if (editing)
            IconButton(
              tooltip: l.actionDelete,
              icon: Icon(Icons.delete_outline, color: context.colors.error),
              onPressed: saving ? null : remove,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (!editing) ...[
            RadioGroup<ReminderPreset>(
              groupValue: draft.preset,
              onChanged: (v) => choosePreset(v!),
              child: Column(
                children: [
                  for (final p in ReminderPreset.values)
                    RadioListTile<ReminderPreset>(
                      contentPadding: EdgeInsets.zero,
                      value: p,
                      secondary: Icon(p.icon),
                      title: Text(p.label(context)),
                      subtitle: Text(p.hint(context)),
                    ),
                ],
              ),
            ),
            const Divider(),
          ] else
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(preset.icon),
              title: Text(preset.label(context)),
              subtitle: draft.docId == null
                  ? null
                  : Text(l.remindersLinkedDocument(draft.docId!)),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: name,
            maxLength: 100,
            onChanged: (_) => setState(() => nameEdited = true),
            decoration: InputDecoration(labelText: l.remindersName),
          ),
          if (preset.usesField) ...[
            if (dateFields.isEmpty && !unknownField)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.info_outline),
                title: Text(l.remindersNoDateFields),
              )
            else
              DropdownButtonFormField<int>(
                initialValue: draft.fieldId,
                isExpanded: true,
                decoration: InputDecoration(labelText: l.remindersDateField),
                items: [
                  for (final f in dateFields)
                    DropdownMenuItem(value: f.id, child: Text(f.name)),
                  if (unknownField)
                    DropdownMenuItem(
                      value: draft.fieldId,
                      child: Text('#${draft.fieldId}'),
                    ),
                ],
                onChanged: (v) => setState(() => draft.fieldId = v),
              ),
            const SizedBox(height: 12),
          ],
          if (!draft.isCustom) ...[
            TextField(
              controller: days,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: switch (preset) {
                  ReminderPreset.inboxAge => l.remindersInboxDays,
                  ReminderPreset.invoiceOverdue => l.remindersDaysAfter,
                  _ =>
                    (draft.direction ?? preset.direction) == 'after'
                        ? l.remindersDaysAfter
                        : l.remindersDaysBefore,
                },
                errorText: _daysValid ? null : '0–3650',
              ),
            ),
            _tile(
              Icons.schedule,
              l.remindersTime,
              draft.time,
              () => pickTime(draft.time, (v) => draft.time = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.remindersRepeat),
              value: repeating,
              onChanged: (v) => setState(() => repeating = v),
            ),
            if (repeating)
              TextField(
                controller: repeat,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: l.remindersRepeatHours,
                  errorText: _repeatValid ? null : '1–8760',
                ),
              ),
          ] else ...[
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, label: Text(l.remindersOneTime)),
                ButtonSegment(value: false, label: Text(l.remindersRecurring)),
              ],
              selected: {draft.oneTime},
              onSelectionChanged: (s) => setState(() {
                draft.oneTime = s.first;
                if (draft.oneTime) draft.at ??= _suggestAt();
              }),
            ),
            if (draft.oneTime) ...[
              _tile(
                Icons.event,
                l.remindersWhen,
                draft.at == null
                    ? l.remindersPickDateTime
                    : formatReminderTime(context, draft.at!),
                pickAt,
              ),
              if (_atInPast)
                Text(
                  l.remindersPastTime,
                  style: context.text.bodySmall?.copyWith(
                    color: context.colors.error,
                  ),
                ),
            ] else ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<ReminderFrequency>(
                initialValue: draft.frequency,
                decoration: InputDecoration(labelText: l.remindersFrequency),
                items: [
                  for (final f in ReminderFrequency.values)
                    DropdownMenuItem(value: f, child: Text(f.label(context))),
                ],
                onChanged: (v) =>
                    setState(() => draft.frequency = v ?? draft.frequency),
              ),
              const SizedBox(height: 8),
              if (draft.frequency == ReminderFrequency.weekly)
                DropdownButtonFormField<int>(
                  initialValue: draft.weekday,
                  decoration: InputDecoration(labelText: l.remindersWeekday),
                  items: [
                    for (var d = 0; d < 7; d++)
                      // 2024-01-01 was a Monday; weekday 0 = Monday as in the server.
                      DropdownMenuItem(
                        value: d,
                        child: Text(
                          DateFormat.EEEE(locale)
                              .format(DateTime(2024, 1, 1 + d)),
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => draft.weekday = v ?? 0),
                ),
              if (draft.frequency == ReminderFrequency.yearly)
                DropdownButtonFormField<int>(
                  initialValue: draft.month,
                  decoration: InputDecoration(labelText: l.remindersMonth),
                  items: [
                    for (var m = 1; m <= 12; m++)
                      DropdownMenuItem(
                        value: m,
                        child: Text(
                          DateFormat.MMMM(locale).format(DateTime(2024, m)),
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => draft.month = v ?? 1),
                ),
              if (draft.frequency == ReminderFrequency.monthly ||
                  draft.frequency == ReminderFrequency.yearly) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  initialValue: draft.day,
                  decoration: InputDecoration(labelText: l.remindersDayOfMonth),
                  items: [
                    for (var d = 1; d <= 31; d++)
                      DropdownMenuItem(value: d, child: Text('$d')),
                  ],
                  onChanged: (v) => setState(() => draft.day = v ?? 1),
                ),
              ],
              _tile(
                Icons.schedule,
                l.remindersTime,
                draft.time,
                () => pickTime(draft.time, (v) => draft.time = v),
              ),
            ],
          ],
          const SizedBox(height: 8),
          TextField(
            controller: zone,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: l.remindersTimeZone,
              helperText: l.remindersTimeZoneHint,
              errorText: _zoneValid ? null : l.remindersTimeZoneUnknown,
            ),
          ),
          // The hosted relay knows no priorities: every reminder uses the reminder channel.
          if (ref.watch(reminderBackendProvider).value != ReminderBackend.hosted) ...[
          const SizedBox(height: 12),
          Text(l.pushPriority, style: context.text.labelLarge),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: [
              for (final p in reminderPriorities)
                ButtonSegment(value: p, label: Text(priorityLabel(context, p))),
            ],
            selected: {draft.priority},
            onSelectionChanged: (s) => setState(() => draft.priority = s.first),
          ),
          ],
          if (!draft.isCustom) ...[
            SectionHeader(l.remindersFilters),
            if (!draft.conditionsEditable)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.info_outline),
                title: Text(l.remindersAdvancedFilters),
              )
            else ...[
              _filterTile(
                l.pushTags,
                lookup.tags,
                draft.filters.tags,
                (v) => draft.filters = RuleFilters(
                  tags: v,
                  correspondents: draft.filters.correspondents,
                  documentTypes: draft.filters.documentTypes,
                ),
              ),
              _filterTile(
                l.pushCorrespondents,
                lookup.correspondents,
                draft.filters.correspondents,
                (v) => draft.filters = RuleFilters(
                  tags: draft.filters.tags,
                  correspondents: v,
                  documentTypes: draft.filters.documentTypes,
                ),
              ),
              _filterTile(
                l.pushDocumentTypes,
                lookup.documentTypes,
                draft.filters.documentTypes,
                (v) => draft.filters = RuleFilters(
                  tags: draft.filters.tags,
                  correspondents: draft.filters.correspondents,
                  documentTypes: v,
                ),
              ),
            ],
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.pushEnabled),
            value: draft.enabled,
            onChanged: (v) => setState(() => draft.enabled = v),
          ),
          if (serverError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                serverError!,
                style: context.text.bodyMedium?.copyWith(
                  color: context.colors.error,
                ),
              ),
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _valid && !saving ? save : null,
            child: Text(l.actionSave),
          ),
        ],
      ),
    );
  }
}
