import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/app/router.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:paperdeck/features/documents/document_detail_screen.dart';
import 'package:paperdeck/features/documents/documents_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/fake_adapter.dart';

class _Session extends SessionNotifier {
  _Session(this.account, this.client);
  final ServerAccount account;
  final PaperlessClient client;

  @override
  Future<Session> build() async => Session(accounts: [account], active: account, client: client);
}

const account = ServerAccount(id: 'a1', baseUrl: 'https://paperless.example.com', username: 'test');

/// The shell schedules its own timers (sync, push, widget); let them expire before the test ends.
Future<void> drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late CacheDb db;

  setUp(() async {
    db = await CacheDb.open(inMemoryDatabasePath, factory: databaseFactoryFfi);
  });
  tearDown(() => db.close());

  Future<GoRouter> pumpApp(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final adapter = FakeAdapter()
      ..on('GET', '/api/documents/', (_) => FakeResponse(200, json: {'count': 0, 'results': []}))
      ..on('GET', '/api/statistics/', (_) => FakeResponse(200, json: {}));
    final client = PaperlessClient(baseUrl: '', token: '', dio: fakeDio(adapter));
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => _Session(account, client)),
        cacheDbProvider.overrideWithValue(db),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      retry: (_, _) => null,
    );
    addTearDown(container.dispose);
    await container.read(sessionProvider.future);
    final router = container.read(routerProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: AppTheme.dark(),
          routerConfig: router,
        ),
      ),
    );
    // The shell runs timers (sync, widget, push), so pump fixed frames instead of pumpAndSettle.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return router;
  }

  testWidgets('a document route with a non-numeric id falls back to the document list', (tester) async {
    final router = await pumpApp(tester);
    router.go('/documents/abc');
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
    expect(find.byType(DocumentDetailScreen), findsNothing);
    expect(find.byType(DocumentsScreen), findsOneWidget);
    expect(router.state.matchedLocation, Routes.documents);
    await drainTimers(tester);
  });

  testWidgets('a document route with a valid id opens the detail screen', (tester) async {
    final router = await pumpApp(tester);
    router.go(Routes.document(7));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(router.state.matchedLocation, '/documents/7');
    expect(find.byType(DocumentDetailScreen), findsOneWidget);
    await drainTimers(tester);
  });
}
