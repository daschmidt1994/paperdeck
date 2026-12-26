import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/push/hosted/hosted_card.dart';
import 'package:paperdeck/features/push/hosted/hosted_platform.dart';
import 'package:paperdeck/features/push/hosted/hosted_setup_screen.dart';
import 'package:paperdeck/features/push/push_settings_card.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../../helpers/fake_adapter.dart';
import 'harness.dart';

Future<Harness> pump(WidgetTester tester, Widget child, {Future<void> Function(Harness h)? prepare}) async {
  tester.view.physicalSize = const Size(400, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = (await tester.runAsync(() async {
    final h = await Harness.create();
    await prepare?.call(h);
    return h;
  }))!;
  addTearDown(h.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.light(),
        home: child,
      ),
    ),
  );
  await settle(tester);
  return h;
}

/// Progress indicators never settle, so pump a bounded number of frames.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> start(WidgetTester tester, [String label = 'Set up']) async {
  await tester.tap(find.widgetWithText(FilledButton, label));
  await settle(tester);
}

Future<void> arrive(WidgetTester tester, Harness h) async {
  h.container.read(hostedTestArrivalsProvider).add('inst-1');
  await settle(tester);
}

const success = 'The test notification arrived. Push is set up.';

void main() {
  testWidgets('creates instance and workflow, subscribes and waits for the test push', (tester) async {
    final h = await pump(tester, const HostedSetupScreen());
    h.workflows.add({'id': 3, 'name': 'Sort', 'order': 4, 'actions': <Object>[]});
    await start(tester);

    // The test was sent, but success is only shown once the push arrives.
    expect(h.relayCalls, contains('POST /v1/instances/inst-1/test'));
    expect(find.text(success), findsNothing);
    await arrive(tester, h);
    expect(find.text(success), findsOneWidget);

    expect(h.platform.nonces, ['nonce-1/42']);
    expect(h.relayBody('POST', '/v1/installations'), {
      'nonce': 'nonce-1',
      'integrity_token': 'integrity',
      'platform': 'android',
      'fcm_token': 'fcm-1',
      'locale': 'en',
    });
    expect(h.workflows.last['order'], 5);
    expect(h.workflows.last['actions'][0]['webhook']['headers'], {'X-Paperdeck-Secret': 'hook-1'});
    expect(h.relayBody('PUT', '/v1/instances/inst-1/subscription'), {
      'username': 'daniel',
      'enabled': true,
      'quiet_hours': null,
    });
    final stored = await tester.runAsync(() => h.store.account('a1'));
    expect(stored!.instanceId, 'inst-1');
  });

  testWidgets('joins the instance of an existing workflow', (tester) async {
    final h = await pump(tester, const HostedSetupScreen());
    // Another device set it up: view permission is enough to join.
    h.permissions = ['view_workflow'];
    h.workflows.add({
      'id': 7,
      'name': 'Paperdeck Push',
      'enabled': true,
      'actions': [
        {
          'id': 1,
          'type': 4,
          'webhook': {
            'id': 2,
            'url': '$relayUrl/v1/hooks/inst-1',
            'headers': {'X-Paperdeck-Secret': 'shared'},
          },
        },
      ],
    });
    await start(tester);
    await arrive(tester, h);
    expect(find.text(success), findsOneWidget);
    expect(h.relayBody('POST', '/v1/instances/inst-1/join'), {'webhook_secret': 'shared'});
    expect(h.relayCalls, isNot(contains('POST /v1/instances')));
    expect(h.paperless.requests.where((r) => r.method != 'GET'), isEmpty);
  });

  testWidgets('repairs a workflow whose secret the relay rejects', (tester) async {
    final h = await pump(tester, const HostedSetupScreen());
    h.relay.on('POST', '/v1/instances/old/join', (_) => FakeResponse(401, json: {'detail': 'unauthorized'}));
    h.workflows.add({
      'id': 7,
      'enabled': true,
      'actions': [
        {
          'id': 1,
          'type': 4,
          'webhook': {
            'id': 2,
            'url': '$relayUrl/v1/hooks/old',
            'headers': {'X-Paperdeck-Secret': 'stale'},
          },
        },
      ],
    });
    await start(tester);
    await arrive(tester, h);
    expect(find.text(success), findsOneWidget);
    final webhook = h.workflows.single['actions'][0]['webhook'];
    expect(webhook['url'], '$relayUrl/v1/hooks/inst-1');
    expect(webhook['headers'], {'X-Paperdeck-Secret': 'hook-1'});
    expect(webhook['id'], 2);
  });

  testWidgets('stops at an old server and continues after a retry', (tester) async {
    final h = await pump(tester, const HostedSetupScreen());
    h.apiVersion = '9';
    await start(tester);
    expect(find.text('Paperdeck Push needs Paperless-ngx 3.0 or newer.'), findsOneWidget);
    expect(h.relay.requests, isEmpty);
    h.apiVersion = '10';
    await start(tester, 'Try again');
    await arrive(tester, h);
    expect(find.text(success), findsOneWidget);
  });

  testWidgets('explains missing permissions before registering anything', (tester) async {
    final h = await pump(tester, const HostedSetupScreen());
    h.permissions = ['view_workflow'];
    await start(tester);
    expect(find.textContaining('may not add workflows'), findsOneWidget);
    h.permissions = [];
    await start(tester, 'Try again');
    expect(find.textContaining('may not view workflows'), findsOneWidget);
    expect(h.relay.requests, isEmpty);
  });

  testWidgets('denied notifications and a full instance are reported', (tester) async {
    final h = await pump(tester, const HostedSetupScreen());
    h.platform.permission = false;
    await start(tester);
    expect(find.textContaining('Notifications are not allowed'), findsOneWidget);
    h.platform.permission = true;
    h.relay.on('POST', '/v1/instances', (_) => FakeResponse(409, json: {'detail': 'instance_full'}));
    await start(tester, 'Try again');
    expect(find.text('The device limit for this Paperless server is reached.'), findsOneWidget);
  });

  testWidgets('a missing test push is a failure that can be left', (tester) async {
    await pump(tester, const HostedSetupScreen());
    await start(tester);
    await tester.pump(const Duration(seconds: 46));
    await settle(tester);
    expect(find.textContaining('did not arrive'), findsOneWidget);
    expect(find.text(success), findsNothing);
    expect(find.text('Close without test'), findsOneWidget);
  });

  testWidgets('settings offer both modes and switch to the hosted card', (tester) async {
    final h = await pump(tester, const Scaffold(body: SingleChildScrollView(child: PushSettingsCard())));
    await tester.tap(find.text('Notifications').first);
    await settle(tester);
    expect(find.text('Paperdeck Push (recommended)'), findsOneWidget);
    expect(find.text('Own push server'), findsOneWidget);

    await tester.tap(find.text('Paperdeck Push (recommended)'));
    await settle(tester);
    await start(tester);
    await arrive(tester, h);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.byType(HostedPushCard), findsOneWidget);
    expect(find.text('Own push server'), findsNothing);
  });

  testWidgets('the card removes push and, on request, the workflow', (tester) async {
    final h = await pump(
      tester,
      const Scaffold(body: SingleChildScrollView(child: PushSettingsCard())),
      prepare: (h) => h.subscribed(),
    );
    h.workflows.add({
      'id': 7,
      'enabled': true,
      'actions': [
        {
          'id': 1,
          'type': 4,
          'webhook': {'id': 2, 'url': '$relayUrl/v1/hooks/inst-1', 'headers': <String, String>{}},
        },
      ],
    });
    await tester.tap(find.text('Notifications').first);
    await settle(tester);
    await tester.tap(find.text('Remove Paperdeck Push'));
    await settle(tester);
    await tester.tap(find.text('Also remove the Paperless workflow'));
    await tester.tap(find.text('Continue'));
    await settle(tester);
    expect(h.workflows, isEmpty);
    expect(h.relayCalls, containsAll(['DELETE /v1/instances/inst-1/subscription', 'DELETE /v1/installations/me']));
    expect(find.byType(HostedPushCard), findsNothing);
  });
}
