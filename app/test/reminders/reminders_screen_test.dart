import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/notifications/notifications_providers.dart';
import 'package:paperdeck/features/push/push_server_client.dart';
import 'package:paperdeck/features/push/push_server_store.dart';
import 'package:paperdeck/features/reminders/document_reminder.dart';
import 'package:paperdeck/features/reminders/reminders_screen.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

const _paired = PushServerConnection(
  url: 'https://push.example.com',
  apiToken: 'secret',
  instanceId: 'inst',
  deviceId: 'dev',
  transport: 'fcm',
);

Json _reminder(
  String id,
  String name, {
  String kind = 'custom',
  Json? config,
  bool enabled = true,
  String? error,
  String instance = 'inst',
}) => {
  'id': id,
  'name': name,
  'instance_id': instance,
  'kind': kind,
  'config':
      config ??
      {
        'at': '2027-03-01T08:00:00',
        'tz': 'Europe/Vienna',
        'event_type': 'reminder',
      },
  'conditions': null,
  'priority': 'default',
  'repeat_hours': null,
  'enabled': enabled,
  'last_fired_at': null,
  'next_run_at': enabled ? '2027-03-01T07:00:00' : null,
  'last_error': error,
  'created_at': '2026-12-01T10:00:00',
};

ProviderContainer _container(
  FakeAdapter adapter, {
  PushServerConnection? connection = _paired,
}) => ProviderContainer.test(
  retry: (_, _) => null,
  overrides: [
    activeAccountProvider.overrideWithValue(
      const ServerAccount(
        id: 'local',
        baseUrl: 'https://p.example.com',
        username: 'u',
      ),
    ),
    pushConnectionProvider.overrideWith((_) async => connection),
    pushClientFactoryProvider.overrideWithValue(
      (c) => PushServerClient(
        baseUrl: c.url,
        token: c.apiToken,
        dio: fakeDio(adapter, baseUrl: c.url),
      ),
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget home,
) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => home),
      GoRoute(
        path: '/settings',
        builder: (_, _) => const Text('settings page'),
      ),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.dark(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('reminder list', () {
    testWidgets(
      'shows reminders of the paired instance with schedule and error',
      (tester) async {
        final adapter = FakeAdapter()
          ..on(
            'GET',
            '/api/v1/reminders',
            (_) => FakeResponse(
              200,
              json: [
                _reminder('1', 'Pay rent', error: 'Paperless unreachable'),
                _reminder('2', 'Other instance', instance: 'elsewhere'),
                _reminder('3', 'Paused one', enabled: false),
              ],
            ),
          );
        await _pump(tester, _container(adapter), const RemindersScreen());
        expect(find.text('Pay rent'), findsOneWidget);
        expect(find.textContaining('Next check:'), findsOneWidget);
        expect(find.text('Paperless unreachable'), findsOneWidget);
        expect(find.text('Other instance'), findsNothing);
        expect(find.text('Paused one'), findsOneWidget);
        final error = tester.widget<Text>(find.text('Paperless unreachable'));
        final context = tester.element(find.text('Paperless unreachable'));
        expect(error.style?.color, Theme.of(context).colorScheme.error);
        expect(find.byType(FloatingActionButton), findsOneWidget);
      },
    );

    testWidgets('empty state', (tester) async {
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/reminders', (_) => FakeResponse(200, json: []));
      await _pump(tester, _container(adapter), const RemindersScreen());
      expect(find.text('No reminders yet'), findsOneWidget);
    });

    testWidgets('error state offers retry', (tester) async {
      var fail = true;
      final adapter = FakeAdapter()
        ..on(
          'GET',
          '/api/v1/reminders',
          (_) => fail
              ? FakeResponse(500)
              : FakeResponse(200, json: [_reminder('1', 'Pay rent')]),
        );
      await _pump(tester, _container(adapter), const RemindersScreen());
      expect(find.text('Retry'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Pay rent'), findsOneWidget);
    });

    testWidgets(
      'not paired: explanation and button to the settings, no request',
      (tester) async {
        final adapter = FakeAdapter();
        await _pump(
          tester,
          _container(adapter, connection: null),
          const RemindersScreen(),
        );
        expect(find.text('Push server not connected'), findsOneWidget);
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(adapter.requests, isEmpty);
      },
    );

    testWidgets('not paired standalone button opens the settings', (
      tester,
    ) async {
      await _pump(
        tester,
        _container(FakeAdapter(), connection: null),
        const Scaffold(body: RemindersNotPaired()),
      );
      await tester.tap(find.text('Open notification settings'));
      await tester.pumpAndSettle();
      expect(find.text('settings page'), findsOneWidget);
    });

    testWidgets('the switch pauses a reminder via PATCH', (tester) async {
      final adapter = FakeAdapter()
        ..on(
          'GET',
          '/api/v1/reminders',
          (_) => FakeResponse(200, json: [_reminder('1', 'Pay rent')]),
        )
        ..on(
          'PATCH',
          '/api/v1/reminders/1',
          (_) => FakeResponse(
            200,
            json: _reminder('1', 'Pay rent', enabled: false),
          ),
        );
      await _pump(tester, _container(adapter), const RemindersScreen());
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      final patch = adapter.requests.firstWhere((r) => r.method == 'PATCH');
      expect(jsonDecode(patch.body!), {'enabled': false});
    });

    testWidgets('swipe deletes after confirmation', (tester) async {
      final adapter = FakeAdapter()
        ..on(
          'GET',
          '/api/v1/reminders',
          (_) => FakeResponse(200, json: [_reminder('1', 'Pay rent')]),
        )
        ..on('DELETE', '/api/v1/reminders/1', (_) => FakeResponse(204));
      await _pump(tester, _container(adapter), const RemindersScreen());
      await tester.drag(find.text('Pay rent'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Delete reminder?'), findsOneWidget);
      expect(adapter.requests.where((r) => r.method == 'DELETE'), isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(adapter.requests.where((r) => r.method == 'DELETE'), hasLength(1));
    });
  });

  group('remind me sheet', () {
    final doc = Document.fromJson({'id': 42, 'title': 'Electricity bill'});

    Widget host() => Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => showRemindSheet(context, doc),
            child: const Text('open'),
          ),
        ),
      ),
    );

    testWidgets(
      'a quick choice creates a custom reminder bound to the document',
      (tester) async {
        final adapter = FakeAdapter()
          ..on('GET', '/api/v1/reminders', (_) => FakeResponse(200, json: []))
          ..on(
            'POST',
            '/api/v1/reminders',
            (_) => FakeResponse(201, json: _reminder('9', 'x')),
          );
        await _pump(tester, _container(adapter), host());
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('In 1 week'));
        await tester.pumpAndSettle();
        final body = jsonDecode(
          adapter.requests.firstWhere((r) => r.method == 'POST').body!,
        ) as Map;
        expect(body['kind'], 'custom');
        expect(body['instance_id'], 'inst');
        expect(body['name'], 'Reminder: Electricity bill');
        final config = body['config'] as Map;
        expect(config['doc_id'], 42);
        expect(config['at'], matches(RegExp(r'^\d{4}-\d\d-\d\dT08:00:00$')));
        expect(find.textContaining('Reminder set for'), findsOneWidget);
      },
    );

    testWidgets('a server validation text is shown inside the sheet', (
      tester,
    ) async {
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/reminders', (_) => FakeResponse(200, json: []))
        ..on(
          'POST',
          '/api/v1/reminders',
          (_) => FakeResponse(
            422,
            json: {
              'detail': 'invalid reminder: the reminder time lies in the past',
            },
          ),
        );
      await _pump(tester, _container(adapter), host());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tomorrow, 08:00'));
      await tester.pumpAndSettle();
      expect(
        find.text('invalid reminder: the reminder time lies in the past'),
        findsOneWidget,
      );
    });

    testWidgets('not paired: explanation instead of choices', (tester) async {
      final adapter = FakeAdapter();
      await _pump(tester, _container(adapter, connection: null), host());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Push server not connected'), findsOneWidget);
      expect(find.text('In 1 week'), findsNothing);
      await tester.tap(find.text('Open notification settings'));
      await tester.pumpAndSettle();
      expect(find.text('settings page'), findsOneWidget);
      expect(adapter.requests, isEmpty);
    });
  });
}
