import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:paperdeck/app/router.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/features/security/app_lock.dart';
import 'package:paperdeck/features/widget/widget_actions.dart';
import 'package:paperdeck/features/widget/widget_bridge.dart';
import 'package:paperdeck/features/widget/widget_launch.dart';
import 'package:paperdeck/features/widget/widget_snapshot.dart';
import 'package:paperdeck/features/widget/widget_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/fake_adapter.dart';

class FakeBridge implements WidgetBridge {
  final published = <WidgetSnapshot>[];
  final taps = StreamController<WidgetAction>.broadcast();

  @override
  bool get supported => true;

  @override
  Future<void> publish(WidgetSnapshot snapshot) async => published.add(snapshot);

  @override
  Future<void> markNew() async {}

  @override
  Stream<WidgetAction> get launches => taps.stream;
}

class _Session extends SessionNotifier {
  _Session(this.account, this.client);
  final ServerAccount? account;
  final PaperlessClient? client;

  @override
  Future<Session> build() async =>
      account == null ? const Session(accounts: []) : Session(accounts: [account!], active: account, client: client);
}

const account = ServerAccount(
  id: 'a1',
  baseUrl: 'https://user:secret@paperless.example.com',
  username: 'test',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late FakeAdapter adapter;
  late CacheDb db;
  late FakeBridge bridge;

  setUp(() async {
    db = await CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfi);
    adapter = FakeAdapter()
      ..on('GET', '/api/statistics/', (_) => FakeResponse(200, json: {'documents_total': 99, 'documents_inbox': 2}))
      ..on(
        'GET',
        '/api/documents/',
        (r) => FakeResponse(
          200,
          json: {
            'count': 2,
            'results': [
              {'id': 11, 'title': 'Invoice'},
              {'id': 12, 'title': 'Letter'},
            ],
          },
        ),
      );
    bridge = FakeBridge();
  });
  tearDown(() => db.close());

  Future<ProviderContainer> container({
    ServerAccount? active = account,
    Map<String, Object> prefs = const {},
    GoRouter? router,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final p = await SharedPreferences.getInstance();
    final client = PaperlessClient(baseUrl: '', token: '', dio: fakeDio(adapter));
    final c = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => _Session(active, client)),
        cacheDbProvider.overrideWithValue(db),
        sharedPreferencesProvider.overrideWithValue(p),
        widgetBridgeProvider.overrideWithValue(bridge),
        if (router != null) routerProvider.overrideWithValue(router),
      ],
      retry: (_, _) => null,
    );
    addTearDown(c.dispose);
    await c.read(sessionProvider.future);
    return c;
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 300));

  test('publishes counts, label without credentials and up to three titles', () async {
    final c = await container();
    c.listen(widgetSyncProvider, (_, _) {}); // the app watches it for its whole life
    await settle();
    final s = bridge.published.last;
    expect(s.signedIn, isTrue);
    expect(s.inbox, 2);
    expect(s.total, 99);
    expect(s.accountLabel, 'paperless.example.com');
    expect(s.documents.map((d) => d.title), ['Invoice', 'Letter']);
    expect(s.toPrefs().values.join(), isNot(contains('secret')));
    final query = adapter.requests.firstWhere((r) => r.path == '/api/documents/').query;
    expect(query['page_size'], '3');
  });

  test('titles off: documents are not even requested', () async {
    final c = await container(prefs: {'widgetShowTitles': false});
    c.listen(widgetSyncProvider, (_, _) {}); // the app watches it for its whole life
    await settle();
    expect(bridge.published.last.documents, isEmpty);
    expect(bridge.published.last.inbox, 2);
    expect(adapter.requests.where((r) => r.path == '/api/documents/'), isEmpty);
  });

  test('switching the title setting republishes without titles', () async {
    final c = await container();
    c.listen(widgetSyncProvider, (_, _) {}); // the app watches it for its whole life
    await settle();
    expect(bridge.published.last.documents, isNotEmpty);
    await c.read(appSettingsProvider.notifier).update((s) => s.copyWith(widgetShowTitles: false));
    await settle();
    expect(bridge.published.last.documents, isEmpty);
    expect(bridge.published.last.showTitles, isFalse);
  });

  test('logout publishes the signed-out state', () async {
    final c = await container(active: null);
    c.listen(widgetSyncProvider, (_, _) {}); // the app watches it for its whole life
    await settle();
    expect(bridge.published.single.signedIn, isFalse);
    expect(adapter.requests, isEmpty);
  });

  testWidgets('a tap opens the inbox once the app is unlocked', (tester) async {
    final router = GoRouter(
      routes: [
        for (final path in ['/', Routes.inbox]) GoRoute(path: path, builder: (_, _) => const SizedBox()),
      ],
    );
    final c = await container(router: router);
    c.listen(widgetLaunchProvider, (_, _) {});
    c.read(appLockCoverProvider).value = true;
    bridge.taps.add(const WidgetOpenInbox());
    await tester.runAsync(settle);
    await tester.pump();
    expect(router.routeInformationProvider.value.uri.path, '/');
    c.read(appLockCoverProvider).value = false;
    await tester.runAsync(settle);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(router.routeInformationProvider.value.uri.path, Routes.inbox);
  });

  testWidgets('taps are dropped when nobody is logged in', (tester) async {
    final router = GoRouter(
      routes: [
        for (final path in ['/', Routes.inbox]) GoRoute(path: path, builder: (_, _) => const SizedBox()),
      ],
    );
    final c = await container(active: null, router: router);
    c.listen(widgetLaunchProvider, (_, _) {});
    bridge.taps.add(const WidgetOpenInbox());
    await tester.runAsync(settle);
    await tester.pump();
    expect(router.routeInformationProvider.value.uri.path, '/');
  });
}
