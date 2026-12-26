import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../core/accounts/account_store.dart';
import '../../core/accounts/session.dart';
import '../notifications/notifications_providers.dart';
import '../updates/update_service.dart';
import '../widget/widget_bridge.dart';
import 'hosted/hosted_config.dart';
import 'hosted/hosted_manager.dart';
import 'hosted/hosted_push_handler.dart';
import 'notification_tap.dart';
import 'push_notifications.dart';
import 'push_payload.dart';
import 'push_server_client.dart';
import 'push_server_store.dart';
import 'unified_push.dart';

const _options = FirebaseOptions(
  apiKey: String.fromEnvironment('FIREBASE_API_KEY'),
  appId: String.fromEnvironment('FIREBASE_APP_ID'),
  projectId: String.fromEnvironment('FIREBASE_PROJECT_ID'),
  messagingSenderId: String.fromEnvironment('FIREBASE_SENDER_ID'),
);
bool get firebaseConfigured => [
  _options.apiKey,
  _options.appId,
  _options.projectId,
  _options.messagingSenderId,
].every((v) => v.isNotEmpty);
const _apple = MethodChannel('paperdeck/push');
Future<FirebaseApp>? _firebase;
Future<FirebaseApp> _initFirebase() =>
    _firebase ??= Firebase.initializeApp(options: _options);

@pragma('vm:entry-point')
Future<void> firebaseBackgroundMessage(RemoteMessage message) async {
  if (!firebaseConfigured) return;
  await _initFirebase();
  await initNotifications();
  if (PushPayload(message.data).hosted) {
    await showHostedPushInBackground(message.data);
  } else {
    await showPush(message.data);
  }
  // No widget data is loaded here: only flag the home-screen widget; the app refreshes it when it runs.
  await const HomeWidgetBridge().markNew().ignoreErrors();
}

/// Use registration tokens for the server's HTTP v1 message.token contract.
/// The newer Firebase installation-ID API requires a different sender contract.
Future<String> _registrationToken() async {
  // ignore: deprecated_member_use
  final token = await FirebaseMessaging.instance.getToken();
  if (token == null || token.isEmpty) throw StateError('No FCM token');
  return token;
}

Future<Json> nativeSubscription(String transport) async {
  if (transport == 'apns') {
    final fields = await _apple
        .invokeMapMethod<String, dynamic>('register')
        .timeout(const Duration(seconds: 60));
    if (fields != null) return fields;
  } else if (transport == 'fcm' && firebaseConfigured) {
    await _initFirebase();
    return {'fcm_token': await _registrationToken()};
  }
  throw StateError('Transport unavailable');
}

Future<Map<String, PushServerConnection>> _connections(
  SecureKeyValue kv,
) async {
  final store = PushServerStore(kv);
  final result = <String, PushServerConnection>{};
  for (final a in await AccountStore(kv).accounts()) {
    final c = await store.load(a.id);
    if (c != null && c.deviceId != null) result[a.id] = c;
  }
  return result;
}

Future<void> _refresh(
  SecureKeyValue kv,
  String transport,
  Json fields, [
  String? account,
]) async {
  for (final entry in (await _connections(kv)).entries) {
    final c = entry.value;
    if (c.transport != transport || (account != null && account != entry.key)) {
      continue;
    }
    final api = c.client();
    try {
      await api.patchDevice(c.deviceId!, fields);
    } finally {
      api.close();
    }
  }
}

Future<void> _initUnified(SecureKeyValue kv, [VoidCallback? onForegroundMessage]) async {
  await UnifiedPush.initialize(
    onRefresh: (data, id) =>
        _refresh(kv, 'unifiedpush', data, id).ignoreErrors(),
    onMessage: (data, id) async {
      final c = await PushServerStore(kv).load(id);
      if (c?.transport != 'unifiedpush') return;
      await showPush(data);
      await const HomeWidgetBridge().markNew().ignoreErrors();
      onForegroundMessage?.call();
    },
  );
}

Future<void> unifiedPushBackground() async {
  await initNotifications();
  await _initUnified(PlatformSecureKeyValue());
}

// Optional platform services must not prevent login or interrupt the other transport.
// The settings card retries registration interactively and reports failures.
extension on Future<void> {
  Future<void> ignoreErrors() async {
    try {
      await this;
    } catch (_) {
      return;
    }
  }
}

final pushBootstrapProvider = Provider<void>((ref) {
  unawaited(initPush(ref).ignoreErrors());
});

Future<void> initPush(Ref ref) async {
  if (!Platform.isIOS && !Platform.isAndroid) return;
  final kv = ref.read(secureKeyValueProvider);
  Future<void> open(Json data) async {
    final session = await ref.read(sessionProvider.future);
    if (!session.isLoggedIn) return;
    final map = <String, String>{};
    for (final entry in (await _connections(kv)).entries) {
      final instance = entry.value.instanceId;
      if (instance != null) map[instance] = entry.key;
    }
    final ownServers = {...map.keys};
    if (ref.read(hostedConfigProvider).available) {
      for (final entry in (await ref.read(hostedStoreProvider).accounts()).entries) {
        map[entry.value.instanceId] = entry.key;
      }
    }
    final route = tapRoute(data, map, ownServers);
    if (route == null || !ref.mounted) return;
    final router = ref.read(routerProvider);
    // Pushed, so that "back" returns to the app instead of leaving it.
    if (route == Routes.update || route == Routes.notifications) {
      if (router.state.matchedLocation != route) unawaited(router.push(route));
    } else {
      router.go(route);
    }
  }

  void tap(Json data) {
    // Tapped means done: the system removes the notification itself (autoCancel), the summary follows here.
    unawaited(
      ref.read(trayActionsProvider).dismissEvents([
        for (final e in tappedEvents(data)) ?PushPayload(e).id,
      ]),
    );
    unawaited(open(data).ignoreErrors());
    unawaited(_markTapped(ref, kv, data).ignoreErrors());
  }

  // A push received while the app runs refreshes the unread badge and an open notification centre.
  void arrived() {
    if (ref.mounted) ref.read(pushArrivalsProvider.notifier).bump();
  }

  if (Platform.isIOS) {
    _apple.setMethodCallHandler((call) async {
      if (call.arguments is! Map) return;
      final data = Json.from(call.arguments as Map);
      if (call.method == 'tap') tap(data);
      if (call.method == 'token') {
        await _refresh(kv, 'apns', data).ignoreErrors();
      }
    });
    final launch = await _apple.invokeMapMethod<String, dynamic>(
      'launchPayload',
    );
    if (launch != null) tap(launch);
    if ((await _connections(kv)).values.any((c) => c.transport == 'apns')) {
      await _apple.invokeMethod<void>('renew');
    }
    return;
  }
  final tray = ref.read(trayActionsProvider);
  await initNotifications(tap, ref.read(updatesSupportedProvider)).ignoreErrors();
  unawaited(tray.sync());
  final lifecycle = AppLifecycleListener(onResume: () => unawaited(tray.sync()));
  ref.onDispose(lifecycle.dispose);
  unawaited(_restoreUnified(kv, arrived).ignoreErrors());
  if (!firebaseConfigured) return;
  await _initFirebase();
  FirebaseMessaging.onBackgroundMessage(firebaseBackgroundMessage);
  final messaging = FirebaseMessaging.instance;
  final foreground = FirebaseMessaging.onMessage.listen(
    (m) async {
      await (PushPayload(m.data).hosted ? showHostedPush(ref, m.data) : showPush(m.data)).ignoreErrors();
      arrived();
    },
  );
  final opened = FirebaseMessaging.onMessageOpenedApp.listen(
    (m) => tap(m.data),
  );
  void refresh(String token) {
    unawaited(_refresh(kv, 'fcm', {'fcm_token': token}).ignoreErrors());
    if (ref.read(hostedConfigProvider).available) {
      unawaited(ref.read(hostedManagerProvider).refreshInstallation(fcmToken: token).ignoreErrors());
    }
  }
  // Server addresses FCM registration tokens, not installation IDs.
  // ignore: deprecated_member_use
  final refreshed = messaging.onTokenRefresh.listen(refresh);
  ref.onDispose(() {
    foreground.cancel();
    opened.cancel();
    refreshed.cancel();
  });
  final initial = await messaging.getInitialMessage();
  if (initial != null) tap(initial.data);
  final hosted = ref.read(hostedConfigProvider).available && await ref.read(hostedStoreProvider).installation() != null;
  if (hosted || (await _connections(kv)).values.any((c) => c.transport == 'fcm')) {
    refresh(await _registrationToken());
  }
}

/// Marks the events behind a tapped system notification read on the push server.
Future<void> _markTapped(Ref ref, SecureKeyValue kv, Json data) async {
  final marked = await markTappedRead(data, (await _connections(kv)).values, ref.read(pushClientFactoryProvider));
  if (marked && ref.mounted) ref.read(pushArrivalsProvider.notifier).bump();
}

Future<void> _restoreUnified(SecureKeyValue kv, VoidCallback onMessage) async {
  await _initUnified(kv, onMessage);
  if (await UnifiedPush.current() == null) return;
  for (final entry in (await _connections(kv)).entries) {
    final c = entry.value;
    if (c.transport == 'unifiedpush' && c.vapid != null) {
      await UnifiedPush.renew(entry.key, c.vapid!).ignoreErrors();
    }
  }
}
