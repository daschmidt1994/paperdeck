import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/data/repository.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/offline_views.dart';
import 'package:paperdeck/features/settings/sync_card.dart';
import 'package:paperdeck/features/sync/sync_service.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Sync extends SyncService {
  int runs = 0;

  @override
  SyncProgress build() => const SyncProgress(SyncPhase.idle);

  @override
  Future<void> syncNow({bool repair = false}) async => runs++;
}

void main() {
  testWidgets('offline views screen stores the choice per account, flags unsupported filters and syncs on leave', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final sync = _Sync();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        activeAccountProvider.overrideWithValue(const ServerAccount(id: 'a', baseUrl: 'https://x', username: 'u')),
        syncServiceProvider.overrideWith(() => sync),
        savedViewsProvider.overrideWith(
          (ref) async => const Cached([
            SavedView(id: 7, name: 'Trip', filterRules: [FilterRule(6, '3')]),
            SavedView(id: 9, name: 'Archive', filterRules: [FilterRule(99, 'x')]),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const OfflineViewsScreen())),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsOneWidget);
    expect(
      find.text('Some filters of this view are not supported, so more documents may be stored.'),
      findsOneWidget,
      reason: 'only the view with an unknown rule',
    );

    await tester.tap(find.text('Trip'));
    await tester.pumpAndSettle();
    expect(container.read(offlineViewsProvider), {7});
    expect(prefs.getStringList('offlineViews.a'), ['7']);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(sync.runs, 1, reason: 'a changed selection starts a sync');

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(sync.runs, 1, reason: 'no change, no sync');
  });
}
