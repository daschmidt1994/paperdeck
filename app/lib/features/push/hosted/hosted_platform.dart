import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/app_settings.dart';
import '../push_bootstrap.dart';
import '../push_notifications.dart';

/// Platform services of the hosted mode; tests replace them.
class HostedPlatform {
  const HostedPlatform();

  static const _integrity = MethodChannel('paperdeck/integrity');

  /// Play Integrity token of a *classic* request: only that verdict carries `requestDetails.nonce`, which the relay
  /// checks. Without a cloud project number (development builds) no token is requested.
  Future<String?> integrityToken(String nonce, int cloudProject) async {
    if (cloudProject == 0) return null;
    return _integrity
        .invokeMethod<String>('requestToken', {'nonce': nonce, 'cloudProject': cloudProject})
        .timeout(const Duration(seconds: 45));
  }

  Future<bool> requestPermission() => requestNotifications();

  Future<String> fcmToken() async => (await nativeSubscription('fcm'))['fcm_token'] as String;
}

final hostedPlatformProvider = Provider<HostedPlatform>((_) => const HostedPlatform());

/// Language of notification texts: the app setting, else the device (German or English).
final hostedLocaleProvider = Provider<String>((ref) {
  final code = ref.watch(appSettingsProvider).localeCode ?? PlatformDispatcher.instance.locale.languageCode;
  return code == 'de' ? 'de' : 'en';
});

/// Instance ids of `test` pushes that arrived while the app was running.
final hostedTestArrivalsProvider = Provider<StreamController<String>>((ref) {
  final controller = StreamController<String>.broadcast();
  ref.onDispose(controller.close);
  return controller;
});
