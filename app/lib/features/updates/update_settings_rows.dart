import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/widgets/common.dart';
import '../push/notification_permission.dart';
import '../settings/settings_rows.dart';
import 'update_service.dart';

/// Rows for the "Help & info" settings card: manual check and the automatic-check switch. Empty off Android.
List<Widget> updateSettingsRows(BuildContext context, WidgetRef ref) {
  if (!ref.watch(updatesSupportedProvider)) return const [];
  final l = context.l10n;
  final state = ref.watch(updateControllerProvider);
  final available = ref.watch(availableUpdateProvider);
  final controller = ref.read(updateControllerProvider.notifier);

  final hint = state.checking
      ? l.updateChecking
      : available != null
      ? l.updateCheckAvailableHint('${available.version}')
      : state.lastCheck == null
      ? l.updateCheckHintNever
      : l.updateCheckHintLast(formatDate(context, state.lastCheck));

  Future<void> check() async {
    try {
      final result = await controller.checkNow();
      if (!context.mounted) return;
      if (result == UpdateCheckResult.available) {
        context.push(Routes.update);
      } else {
        showSnack(context, l.updateUpToDate);
      }
    } on UpdateCheckException catch (e) {
      if (!context.mounted) return;
      showSnack(context, switch (e.kind) {
        UpdateCheckError.rateLimited => l.updateCheckRateLimited,
        UpdateCheckError.network => l.updateCheckNetwork,
        UpdateCheckError.invalidResponse => l.updateCheckInvalid,
      });
    }
  }

  return [
    setting(
      Icons.system_update_outlined,
      l.updateCheckNow,
      hint: hint,
      tap: state.checking ? null : check,
      trailing: state.checking
          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : available != null
          ? const Badge(smallSize: 8)
          : null,
    ),
    toggle(Icons.autorenew, l.updateAutoCheck, state.autoCheck, (enabled) async {
      await controller.setAutoCheck(enabled);
      if (enabled && context.mounted) await askForUpdateNotifications(context, ref);
    }, hint: l.updateAutoCheckHint),
  ];
}
