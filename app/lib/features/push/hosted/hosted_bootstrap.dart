import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/accounts/session.dart';
import '../../reminders/hosted_reminder_sync.dart';
import '../../sync/sync_service.dart';
import 'hosted_config.dart';
import 'hosted_keep_alive.dart';
import 'hosted_manager.dart';
import 'hosted_platform.dart';

/// Keeps the relay in step with the app: unsubscribes logged-out accounts and syncs reminders on app start, when
/// accounts change and after every successful sync (manual, on start and periodic).
final hostedBootstrapProvider = Provider<void>((ref) {
  if (!ref.watch(hostedConfigProvider).available) return;

  Future<void> keepAlive({bool force = false}) async {
    try {
      await hostedKeepAlive(
        ref.read(hostedStoreProvider),
        ref.read(hostedClientFactoryProvider),
        now: ref.read(hostedClockProvider)(),
        force: force,
      );
    } catch (_) {
      return; // Offline: the next start, resume or push tries again.
    }
  }

  final lifecycle = AppLifecycleListener(onResume: () => unawaited(keepAlive()));
  ref.onDispose(lifecycle.dispose);

  Future<void> startUp() async {
    // Independent of the reminder sync, which needs the Paperless server to be reachable.
    await keepAlive(force: true);
    try {
      await ref.read(hostedManagerProvider).reconcile();
      await ref.read(hostedReminderSyncProvider).syncAll();
    } catch (_) {
      return; // Repeated on the next start; the settings card reports failures interactively.
    }
  }

  ref.listen(
    sessionProvider.select((s) => s.value?.accounts.map((a) => a.id).join(',')),
    (_, ids) {
      if (ids != null) unawaited(startUp());
    },
    fireImmediately: true,
  );
  // The relay words its notifications in the app language.
  ref.listen(hostedLocaleProvider, (_, _) {
    unawaited(ref.read(hostedManagerProvider).refreshInstallation().catchError((Object _) {}));
  });
  ref.listen(syncServiceProvider.select((s) => s.phase), (_, phase) {
    final id = ref.read(sessionProvider).value?.active?.id;
    if (phase == SyncPhase.complete && id != null) {
      unawaited(ref.read(hostedReminderSyncProvider).syncQuietly(id));
    }
  });
});
