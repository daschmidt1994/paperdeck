import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_providers.dart';
import 'reminder_labels.dart';
import 'reminder_model.dart';
import 'reminders_providers.dart';
import 'reminders_screen.dart';

/// A date custom field of a document that an enabled "before" reminder already watches.
class DateCoverage {
  const DateCoverage({required this.due, required this.daysBefore});
  final DateTime due;
  final int daysBefore;
}

/// The earliest upcoming date of [doc] covered by a `custom_field_date` reminder that fires before the date.
DateCoverage? dateCoverage(
  Document doc,
  Iterable<Reminder> reminders, {
  DateTime? now,
}) {
  final today = now ?? DateTime.now();
  final start = DateTime(today.year, today.month, today.day);
  DateCoverage? best;
  for (final r in reminders) {
    if (r.kind != 'custom_field_date' ||
        !r.enabled ||
        r.config['direction'] == 'after') {
      continue;
    }
    for (final v in doc.customFields) {
      if (v.field != r.fieldId || v.value is! String) continue;
      final due = DateTime.tryParse(v.value as String);
      if (due == null || due.isBefore(start)) continue;
      final days = (r.config['offset_days'] as num?)?.toInt() ?? 0;
      if (best == null || due.isBefore(best.due)) {
        best = DateCoverage(due: due, daysBefore: days);
      }
    }
  }
  return best;
}

Future<void> showRemindSheet(BuildContext context, Document doc) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RemindSheet(doc),
    );

class _RemindSheet extends ConsumerStatefulWidget {
  const _RemindSheet(this.doc);
  final Document doc;

  @override
  ConsumerState<_RemindSheet> createState() => _RemindSheetState();
}

class _RemindSheetState extends ConsumerState<_RemindSheet> {
  bool busy = false;
  String? error;
  final zone = deviceTimeZone();

  Future<void> create(DateTime at) async {
    final l = context.l10n;
    final draft = ReminderDraft(
      preset: ReminderPreset.custom,
      name: documentReminderName(l.remindersNamePrefix, widget.doc.title),
      tz: zone,
      at: at,
      docId: widget.doc.id,
    );
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref.read(reminderActionsProvider).create(draft);
      ref.invalidate(remindersProvider);
      if (!mounted) return;
      final message = l.remindersCreated(formatReminderTime(context, at));
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        if (e is ApiException &&
            e.kind == ApiErrorKind.validation &&
            (e.message?.isNotEmpty ?? false)) {
          error = e.message;
        } else {
          error = errorMessage(context, e);
        }
      });
    }
  }

  Future<void> pickOwn() async {
    final now = nowIn(zone);
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = quickReminderTime(QuickChoice.tomorrow, now);
    final date = await showDatePicker(
      context: context,
      initialDate: today.add(const Duration(days: 1)),
      firstDate: today,
      lastDate: DateTime(today.year + 10),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: tomorrow.hour, minute: 0),
    );
    if (time == null || !mounted) return;
    await create(
      DateTime(date.year, date.month, date.day, time.hour, time.minute),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final connection = ref.watch(pushConnectionProvider);
    final reminders = ref.watch(remindersProvider).value;
    final coverage = reminders == null
        ? null
        : dateCoverage(widget.doc, reminders);
    final labels = {
      QuickChoice.tomorrow: l.remindersTomorrow,
      QuickChoice.inThreeDays: l.remindersInThreeDays,
      QuickChoice.inOneWeek: l.remindersInOneWeek,
      QuickChoice.inOneMonth: l.remindersInOneMonth,
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: connection.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => ErrorView(error: e),
          data: (c) => c == null
              ? RemindersNotPaired(
                  onOpen: () {
                    final router = GoRouter.of(context);
                    Navigator.pop(context);
                    router.push(Routes.settings);
                  },
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      title: Text(
                        l.remindersSheetTitle,
                        style: context.text.titleMedium,
                      ),
                      subtitle: Text(
                        widget.doc.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (coverage != null)
                      ListTile(
                        leading: const Icon(Icons.info_outline),
                        title: Text(
                          l.remindersDueInfo(
                            formatDate(context, coverage.due),
                            coverage.daysBefore,
                          ),
                        ),
                      ),
                    if (busy) const LinearProgressIndicator(),
                    for (final e in labels.entries)
                      ListTile(
                        leading: const Icon(
                          Icons.notifications_active_outlined,
                        ),
                        title: Text(e.value),
                        enabled: !busy,
                        onTap: () {
                          final t = quickReminderTime(e.key, nowIn(zone));
                          create(
                            DateTime(t.year, t.month, t.day, t.hour, t.minute),
                          );
                        },
                      ),
                    ListTile(
                      leading: const Icon(Icons.edit_calendar_outlined),
                      title: Text(l.remindersPickOwn),
                      enabled: !busy,
                      onTap: pickOwn,
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: Text(
                          error!,
                          style: context.text.bodyMedium?.copyWith(
                            color: context.colors.error,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Chip with the next pending reminder of a document; tap opens the editor (edit or delete).
class DocumentReminderChip extends ConsumerWidget {
  const DocumentReminderChip({super.key, required this.docId});
  final int docId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(documentRemindersProvider(docId)).value;
    if (items == null || items.isEmpty) return const SizedBox.shrink();
    final next =
        (items.toList()..sort((a, b) => a.nextRunAt!.compareTo(b.nextRunAt!)))
            .first;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          avatar: const Icon(Icons.notifications_active_outlined, size: 18),
          label: Text(
            context.l10n.remindersChip(
              formatReminderTime(context, next.nextRunAt!),
            ),
          ),
          visualDensity: VisualDensity.compact,
          onPressed: () => openReminderEditor(context, ref, next),
        ),
      ),
    );
  }
}
