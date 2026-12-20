import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'update_installer.dart';
import 'update_service.dart';

/// On app start (Android only): delete APKs of earlier downloads, then run the throttled automatic check.
final updateBootstrapProvider = Provider<void>((ref) {
  if (!ref.read(updatesSupportedProvider)) return;
  unawaited(() async {
    try {
      await ref.read(updateDownloaderProvider).cleanup();
    } on Object {
      // Leftover files are harmless.
    }
    if (ref.mounted) await ref.read(updateControllerProvider.notifier).autoCheckIfDue();
  }());
});
