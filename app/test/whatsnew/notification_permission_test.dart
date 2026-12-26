import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/distribution.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/features/push/notification_permission.dart';
import 'package:paperdeck/features/push/push_notifications.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakePermission implements NotificationPermission {
  FakePermission({this.sdk = 34, this.granted = false});
  final int sdk;
  final bool granted;
  int requests = 0;

  @override
  Future<int> sdkInt() async => sdk;

  @override
  Future<bool> enabled() async => granted;

  @override
  Future<bool> request() async {
    requests++;
    return false;
  }
}

void main() {
  test('asks only where the permission is missing, wanted and never asked before', () {
    bool ask({
      bool supported = true,
      bool autoCheck = true,
      bool asked = false,
      int sdk = 33,
      bool enabled = false,
    }) => shouldAskForUpdateNotifications(
      updatesSupported: supported,
      autoCheck: autoCheck,
      alreadyAsked: asked,
      sdkInt: sdk,
      enabled: enabled,
    );
    expect(ask(), isTrue);
    expect(ask(supported: false), isFalse, reason: 'Play build');
    expect(ask(autoCheck: false), isFalse);
    expect(ask(asked: true), isFalse, reason: 'a denial is respected');
    expect(ask(sdk: 32), isFalse);
    expect(ask(enabled: true), isFalse);
  });

  Future<void> start(WidgetTester tester, FakePermission permission, [Distribution d = Distribution.github]) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          distributionProvider.overrideWithValue(d),
          notificationPermissionProvider.overrideWithValue(permission),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) =>
                  TextButton(onPressed: () => askForUpdateNotifications(context, ref), child: const Text('start')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
  }

  testWidgets('explains once, then requests; never asks again', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final permission = FakePermission();
    await start(tester, permission);
    expect(find.text('Update notifications'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(permission.requests, 1);
    expect((await SharedPreferences.getInstance()).getBool(notificationPermissionAskedKey), isTrue);
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    expect(find.text('Update notifications'), findsNothing);
  });

  testWidgets('"Not now" does not request', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final permission = FakePermission();
    await start(tester, permission);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(permission.requests, 0);
  });

  testWidgets('silent in the Play build', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await start(tester, FakePermission(), Distribution.play);
    expect(find.text('Update notifications'), findsNothing);
  });
}
