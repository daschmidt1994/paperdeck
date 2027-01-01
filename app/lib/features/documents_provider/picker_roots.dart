import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/session.dart';
import '../../core/storage/app_settings.dart';

/// Tells Android's file picker to ask the documents provider for its roots again (`PickerRootsChannel.kt`).
/// A no-op on other platforms.
final pickerRootsChangedProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await const MethodChannel('paperdeck/picker_roots').invokeMethod<void>('changed');
  },
);

/// Tells an open file picker that there is a new scan. A no-op on other platforms.
final pickerScansChangedProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await const MethodChannel('paperdeck/picker_roots').invokeMethod<void>('scansChanged');
  },
);

/// Keeps the file picker in step with everything that decides which roots it may show: the app lock, the setting and
/// the accounts.
final pickerRootsProvider = Provider<void>((ref) {
  Future<void> changed() async {
    final notify = ref.read(pickerRootsChangedProvider);
    try {
      // The provider reads the stored preferences, so they must be written first.
      await ref.read(appSettingsProvider.notifier).saved;
      await notify();
    } catch (_) {
      return; // The provider checks the lock and the setting on every access anyway.
    }
  }

  ref.listen(appSettingsProvider.select((s) => (s.biometricLock, s.showInFilePicker)), (_, _) => unawaited(changed()));
  ref.listen(sessionProvider.select((s) => s.value?.accounts.map((a) => '${a.id} ${a.label}').join('\n')), (
    previous,
    _,
  ) {
    // Null: the stored session was still loading, nothing changed.
    if (previous != null) unawaited(changed());
  });
});
