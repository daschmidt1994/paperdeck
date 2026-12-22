import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import 'reminder_model.dart';

extension ReminderPresetText on ReminderPreset {
  IconData get icon => switch (this) {
    ReminderPreset.invoiceDue => Icons.receipt_long_outlined,
    ReminderPreset.invoiceOverdue => Icons.assignment_late_outlined,
    ReminderPreset.contractExpiring => Icons.history_edu_outlined,
    ReminderPreset.noticePeriod => Icons.event_busy_outlined,
    ReminderPreset.inboxAge => Icons.inbox_outlined,
    ReminderPreset.custom => Icons.notifications_active_outlined,
  };

  String label(BuildContext context) {
    final l = context.l10n;
    return switch (this) {
      ReminderPreset.invoiceDue => l.remindersPresetInvoiceDue,
      ReminderPreset.invoiceOverdue => l.remindersPresetInvoiceOverdue,
      ReminderPreset.contractExpiring => l.remindersPresetContract,
      ReminderPreset.noticePeriod => l.remindersPresetNotice,
      ReminderPreset.inboxAge => l.remindersPresetInbox,
      ReminderPreset.custom => l.remindersPresetCustom,
    };
  }

  String hint(BuildContext context) {
    final l = context.l10n;
    return switch (this) {
      ReminderPreset.invoiceDue => l.remindersPresetInvoiceDueHint,
      ReminderPreset.invoiceOverdue => l.remindersPresetInvoiceOverdueHint,
      ReminderPreset.contractExpiring => l.remindersPresetContractHint,
      ReminderPreset.noticePeriod => l.remindersPresetNoticeHint,
      ReminderPreset.inboxAge => l.remindersPresetInboxHint,
      ReminderPreset.custom => l.remindersPresetCustomHint,
    };
  }
}

extension ReminderFrequencyText on ReminderFrequency {
  String label(BuildContext context) {
    final l = context.l10n;
    return switch (this) {
      ReminderFrequency.daily => l.remindersDaily,
      ReminderFrequency.weekly => l.remindersWeekly,
      ReminderFrequency.monthly => l.remindersMonthly,
      ReminderFrequency.yearly => l.remindersYearly,
    };
  }
}

/// Date and time in the device locale, e.g. "22.12.2026, 08:00".
String formatReminderTime(BuildContext context, DateTime t) =>
    DateFormat.yMd(Localizations.localeOf(context).toString())
        .add_Hm()
        .format(t);
