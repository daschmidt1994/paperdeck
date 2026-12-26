import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../updates/update_service.dart';
import 'push_notifications.dart';

/// Android 13, the first version with the POST_NOTIFICATIONS runtime permission.
const _permissionSdk = 33;

/// Whether to explain and request the notification permission for the update notification. Asked at most once;
/// a denial (here or during push setup) is respected, and older Android versions have no such permission.
bool shouldAskForUpdateNotifications({
  required bool updatesSupported,
  required bool autoCheck,
  required bool alreadyAsked,
  required int sdkInt,
  required bool enabled,
}) => updatesSupported && autoCheck && !alreadyAsked && sdkInt >= _permissionSdk && !enabled;

/// Native side of the permission flow. Faked in tests.
class NotificationPermission {
  const NotificationPermission();

  Future<int> sdkInt() async =>
      await const MethodChannel('paperdeck/device').invokeMethod<int>('sdkInt') ?? 0;

  Future<bool> enabled() => notificationsEnabled();

  Future<bool> request() => requestNotifications();
}

final notificationPermissionProvider = Provider<NotificationPermission>((ref) => const NotificationPermission());

/// Explains and requests the permission where [shouldAskForUpdateNotifications] says so. Does nothing otherwise, so
/// the Play distribution (no updater) never gets here. Never throws.
Future<void> askForUpdateNotifications(BuildContext context, WidgetRef ref) async {
  try {
    if (!ref.read(updatesSupportedProvider)) return;
    final permission = ref.read(notificationPermissionProvider);
    final prefs = ref.read(sharedPreferencesProvider);
    final controller = ref.read(updateControllerProvider.notifier);
    await prefs.reload();
    final ask = shouldAskForUpdateNotifications(
      updatesSupported: true,
      autoCheck: ref.read(updateControllerProvider).autoCheck,
      alreadyAsked: prefs.getBool(notificationPermissionAskedKey) ?? false,
      sdkInt: await permission.sdkInt(),
      enabled: await permission.enabled(),
    );
    if (!ask || !context.mounted) return;
    // Recorded before the dialog: dismissing it in any way counts as an answer.
    await prefs.setBool(notificationPermissionAskedKey, true);
    if (!context.mounted) return;
    final l = context.l10n;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.whatsnewPermissionTitle),
        content: Text(l.whatsnewPermissionBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.whatsnewPermissionLater)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(l.whatsnewPermissionAllow)),
        ],
      ),
    );
    if (accepted != true || !await permission.request()) return;
    // A release found before the permission was granted is announced now.
    await controller.notifyIfNew();
  } on Exception {
    return; // Optional: the dashboard banner still shows the update.
  }
}
