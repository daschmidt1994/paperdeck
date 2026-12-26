import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'update_installer.dart';
import 'update_service.dart';

/// On app start (Android only): delete APKs of earlier downloads, then run the throttled automatic check and notify
/// about a new release. Start and resume are the only triggers: the app has no background work for this.
final updateBootstrapProvider = Provider<void>((ref) {
  if (!ref.read(updatesSupportedProvider)) return;
  Future<void> check() async {
    final controller = ref.read(updateControllerProvider.notifier);
    await controller.autoCheckIfDue();
    if (ref.mounted) await controller.notifyIfNew();
  }

  final lifecycle = AppLifecycleListener(onResume: () => unawaited(check()));
  ref.onDispose(lifecycle.dispose);
  unawaited(() async {
    try {
      await ref.read(updateDownloaderProvider).cleanup();
    } on Object {
      // Leftover files are harmless.
    }
    if (ref.mounted) await check();
  }());
});
