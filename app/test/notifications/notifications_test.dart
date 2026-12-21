import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/notifications/notification_event.dart';
import 'package:paperdeck/features/notifications/notifications_providers.dart';
import 'package:paperdeck/features/notifications/notifications_screen.dart';
import 'package:paperdeck/features/notifications/notifications_watcher.dart';
import 'package:paperdeck/features/push/push_server_client.dart';
import 'package:paperdeck/features/push/push_server_store.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

class _Cache extends Mock implements CacheDb {}

const _paired = PushServerConnection(
  url: 'https://push.example.com',
  apiToken: 'secret',
  instanceId: 'inst',
  deviceId: 'dev',
  transport: 'fcm',
);

Json _event(String id, DateTime ts, {bool read = false, String type = 'document_added', int? doc = 7}) => {
  'id': id,
  'delivery_id': 'd$id',
  'device_id': 'dev',
  'type': type,
  'instance': 'inst',
  'doc': doc,
  'prio': 'normal',
  'ts': ts.toUtc().toIso8601String(),
  'status': 'sent',
  'read': read,
  'rule': null,
};

Json _page(List<Json> items, [String? next]) => {'items': items, 'next_cursor': next};

ProviderContainer _container(
  FakeAdapter adapter, {
  PushServerConnection? connection = _paired,
  List<Override> extra = const [],
}) {
  final cache = _Cache();
  final entries = <(String, String), CachedValue>{};
  when(() => cache.put(any(), any(), any())).thenAnswer((call) async {
    final a = call.positionalArguments;
    entries[(a[0] as String, a[1] as String)] = CachedValue(a[2], DateTime.now());
  });
  when(() => cache.get(any(), any())).thenAnswer((call) async {
    final a = call.positionalArguments;
    return entries[(a[0], a[1])];
  });
  return ProviderContainer.test(
    retry: (_, _) => null,
    overrides: [
      cacheDbProvider.overrideWithValue(cache),
      activeAccountProvider.overrideWithValue(
        const ServerAccount(id: 'local', baseUrl: 'https://p.example.com', username: 'u'),
      ),
      pushConnectionProvider.overrideWith((_) async => connection),
      pushClientFactoryProvider.overrideWithValue(
        (c) => PushServerClient(
          baseUrl: c.url,
          token: c.apiToken,
          dio: fakeDio(adapter, baseUrl: c.url),
        ),
      ),
      ...extra,
    ],
  );
}

Future<GoRouter> _pump(WidgetTester tester, ProviderContainer container, {String locale = 'en'}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const NotificationsScreen()),
      GoRoute(
        path: '/documents/:id',
        builder: (_, s) => Text('doc ${s.pathParameters['id']} ${s.uri.queryParameters['account']}'),
      ),
      GoRoute(path: '/settings', builder: (_, _) => const Text('settings page')),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.dark(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

List<RecordedRequest> _where(FakeAdapter a, String method, String path) =>
    a.requests.where((r) => r.method == method && r.path == path).toList();

void main() {
  group('groupByDay', () {
    test('groups consecutive events by local calendar day', () {
      final now = DateTime.now();
      final noon = DateTime(now.year, now.month, now.day, 12);
      final events = [
        PushEvent.fromJson(_event('1', noon)),
        PushEvent.fromJson(_event('2', noon.subtract(const Duration(hours: 1)))),
        PushEvent.fromJson(_event('3', noon.subtract(const Duration(days: 1)))),
        PushEvent.fromJson(_event('4', noon.subtract(const Duration(days: 5)))),
      ];
      final groups = groupByDay(events);
      expect(groups.map((g) => g.events.length), [2, 1, 1]);
      expect(groups.first.day, DateTime(now.year, now.month, now.day));
      expect(groups[1].day, DateTime(now.year, now.month, now.day - 1));
    });
  });

  group('unread badge', () {
    test('counts unread events of the paired device from the server', () async {
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/events', (r) {
          expect(r.query['unread'], 'true');
          expect(r.query['device'], 'dev');
          return FakeResponse(200, json: _page([_event('1', DateTime.now()), _event('2', DateTime.now())]));
        });
      final c = _container(adapter);
      expect(await c.read(unreadCountProvider.future), 2);
    });

    test('is zero and makes no request when not paired', () async {
      final adapter = FakeAdapter();
      final c = _container(adapter, connection: null);
      expect(await c.read(unreadCountProvider.future), 0);
      expect(adapter.requests, isEmpty);
    });

    test('refreshes when a push arrives', () async {
      var unread = 1;
      final adapter = FakeAdapter()
        ..on(
          'GET',
          '/api/v1/events',
          (_) => FakeResponse(200, json: _page([for (var i = 0; i < unread; i++) _event('$i', DateTime.now())])),
        );
      final c = _container(adapter);
      c.listen(unreadCountProvider, (_, _) {});
      expect(await c.read(unreadCountProvider.future), 1);
      unread = 3;
      c.read(pushArrivalsProvider.notifier).bump();
      expect(await c.read(unreadCountProvider.future), 3);
    });
  });

  testWidgets('watcher refreshes the badge periodically while the app runs', (tester) async {
    final adapter = FakeAdapter()..on('GET', '/api/v1/events', (_) => FakeResponse(200, json: _page([])));
    final c = _container(adapter);
    c.listen(unreadCountProvider, (_, _) {});
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const NotificationsWatcher(interval: Duration(minutes: 2), child: SizedBox()),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
    }

    await settle();
    final before = _where(adapter, 'GET', '/api/v1/events').length;
    await tester.pump(const Duration(minutes: 2));
    await settle();
    expect(before, 1);
    expect(_where(adapter, 'GET', '/api/v1/events'), hasLength(2));
  });

  group('screen', () {
    testWidgets('groups by day, shows unread state and opens the document while marking it read', (tester) async {
      final now = DateTime.now();
      final noon = DateTime(now.year, now.month, now.day, 12);
      final adapter = FakeAdapter()
        ..on(
          'GET',
          '/api/v1/events',
          (_) => FakeResponse(
            200,
            json: _page([
              _event('1', noon),
              _event('2', noon.subtract(const Duration(days: 1)), read: true, type: 'document_failed', doc: null),
            ]),
          ),
        )
        ..on('POST', '/api/v1/events/1/read', (_) => FakeResponse(200, json: {'marked': 1}));
      final c = _container(adapter);
      await _pump(tester, c);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('New document'), findsOneWidget);
      expect(find.text('Document #7'), findsOneWidget);
      expect(find.byKey(const ValueKey('unread-dot')), findsOneWidget);

      await tester.tap(find.text('New document'));
      await tester.pumpAndSettle();
      final read = _where(adapter, 'POST', '/api/v1/events/1/read');
      expect(read, hasLength(1));
      expect(read.single.query['device'], 'dev');
      expect(find.text('doc 7 local'), findsOneWidget);
    });

    testWidgets('shows the Paperless title of the referenced document', (tester) async {
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/events', (_) => FakeResponse(200, json: _page([_event('1', DateTime.now())])))
        ..on('GET', '/api/documents/', (r) {
          expect(r.query['id__in'], '7');
          expect(r.query['fields'], 'id,title');
          return FakeResponse(
            200,
            json: {
              'count': 1,
              'results': [
                {'id': 7, 'title': 'Stromrechnung Dezember'},
              ],
            },
          );
        });
      final paperless = PaperlessClient(
        baseUrl: 'https://p.example.com',
        token: '',
        dio: fakeDio(adapter, baseUrl: 'https://p.example.com'),
      );
      addTearDown(paperless.close);
      await _pump(tester, _container(adapter, extra: [clientProvider.overrideWithValue(paperless)]));
      expect(find.text('Stromrechnung Dezember'), findsOneWidget);
      expect(find.text('Document #7'), findsNothing);
    });

    testWidgets('marks documents that no longer exist (trash) instead of showing a bare number', (tester) async {
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/events', (_) => FakeResponse(200, json: _page([_event('1', DateTime.now())])))
        ..on('GET', '/api/documents/', (_) => FakeResponse(200, json: {'count': 0, 'results': []}));
      final paperless = PaperlessClient(
        baseUrl: 'https://p.example.com',
        token: '',
        dio: fakeDio(adapter, baseUrl: 'https://p.example.com'),
      );
      addTearDown(paperless.close);
      await _pump(tester, _container(adapter, extra: [clientProvider.overrideWithValue(paperless)]));
      expect(find.text('Document #7 · deleted or in the trash'), findsOneWidget);
    });

    testWidgets('German strings', (tester) async {
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/events', (_) => FakeResponse(200, json: _page([_event('1', DateTime.now())])));
      await _pump(tester, _container(adapter), locale: 'de');
      expect(find.text('Benachrichtigungen'), findsOneWidget);
      expect(find.text('Heute'), findsOneWidget);
      expect(find.text('Ungelesen'), findsOneWidget);
    });

    testWidgets('swipe marks read without opening the target', (tester) async {
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/events', (_) => FakeResponse(200, json: _page([_event('1', DateTime.now())])))
        ..on('POST', '/api/v1/events/1/read', (_) => FakeResponse(200, json: {'marked': 1}));
      await _pump(tester, _container(adapter));
      await tester.fling(find.text('New document'), const Offset(-300, 0), 1000);
      await tester.pumpAndSettle();
      // The request is in flight after the swipe animation; let it finish.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(_where(adapter, 'POST', '/api/v1/events/1/read'), hasLength(1));
      expect(find.byKey(const ValueKey('unread-dot')), findsNothing);
      expect(find.text('New document'), findsOneWidget);
    });

    testWidgets('mark all read posts the device and reloads', (tester) async {
      var read = false;
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/events', (_) => FakeResponse(200, json: _page([_event('1', DateTime.now(), read: read)])))
        ..on('POST', '/api/v1/events/read-all', (r) {
          read = true;
          return FakeResponse(200, json: {'marked': 1});
        });
      await _pump(tester, _container(adapter));
      await tester.tap(find.byTooltip('Mark all as read'));
      await tester.pumpAndSettle();
      final calls = _where(adapter, 'POST', '/api/v1/events/read-all');
      expect(calls, hasLength(1));
      expect(calls.single.body, contains('"device":"dev"'));
      expect(find.byKey(const ValueKey('unread-dot')), findsNothing);
    });

    testWidgets('unread filter requests unread=true', (tester) async {
      final adapter = FakeAdapter()
        ..on(
          'GET',
          '/api/v1/events',
          (r) => FakeResponse(200, json: _page(r.query['unread'] == 'true' ? [] : [_event('1', DateTime.now())])),
        );
      await _pump(tester, _container(adapter));
      await tester.tap(find.text('Unread'));
      await tester.pumpAndSettle();
      expect(find.text('No unread notifications'), findsOneWidget);
      expect(adapter.requests.last.query['unread'], 'true');
    });

    testWidgets('empty state', (tester) async {
      final adapter = FakeAdapter()..on('GET', '/api/v1/events', (_) => FakeResponse(200, json: _page([])));
      await _pump(tester, _container(adapter));
      expect(find.text('No notifications'), findsOneWidget);
    });

    testWidgets('not paired shows an explanation and opens the settings', (tester) async {
      final adapter = FakeAdapter();
      await _pump(tester, _container(adapter, connection: null));
      expect(find.text('Push notifications are not set up'), findsOneWidget);
      expect(adapter.requests, isEmpty);
      await tester.tap(find.text('Open push settings'));
      await tester.pumpAndSettle();
      expect(find.text('settings page'), findsOneWidget);
    });

    testWidgets('loads the next page by cursor when scrolling to the end', (tester) async {
      final now = DateTime.now();
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/events', (r) {
          if (r.query['cursor'] == 'c1') {
            return FakeResponse(
              200,
              json: _page([_event('last', now.subtract(const Duration(days: 30)), type: 'reminder', doc: 99)]),
            );
          }
          return FakeResponse(
            200,
            json: _page([
              for (var i = 0; i < 40; i++) _event('$i', now.subtract(Duration(minutes: i)), read: true),
            ], 'c1'),
          );
        });
      await _pump(tester, _container(adapter));
      expect(_where(adapter, 'GET', '/api/v1/events'), hasLength(1));
      await tester.dragUntilVisible(find.text('Document #99'), find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      final calls = _where(adapter, 'GET', '/api/v1/events');
      expect(calls, hasLength(2));
      expect(calls.last.query['cursor'], 'c1');
      expect(find.text('Reminder'), findsOneWidget);
    });

    testWidgets('offline serves the last cached page with a banner', (tester) async {
      var offline = false;
      final adapter = FakeAdapter()
        ..on('GET', '/api/v1/events', (r) {
          if (offline) throw DioException(requestOptions: r.options, type: DioExceptionType.connectionError);
          return FakeResponse(200, json: _page([_event('1', DateTime.now())]));
        });
      final c = _container(adapter);
      await _pump(tester, c);
      expect(find.textContaining('Offline'), findsNothing);
      offline = true;
      c.invalidate(notificationsProvider(false));
      await tester.pumpAndSettle();
      expect(find.textContaining('Offline'), findsOneWidget);
      expect(find.text('New document'), findsOneWidget);
    });
  });
}
