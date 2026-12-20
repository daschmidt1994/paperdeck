import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/features/sync/sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ScheduledSync extends SyncService {
  int starts = 0;

  @override
  Future<void> syncNow({bool repair = false}) async {
    starts++;
  }
}

class _AccountSession extends SessionNotifier {
  @override
  Future<Session> build() async {
    const account = ServerAccount(id: 'a', baseUrl: 'https://example.com', username: 'test');
    return const Session(accounts: [account], active: account);
  }
}

void main() {
  testWidgets('sync starts once and timers follow the foreground lifecycle and interval preference', (tester) async {
    SharedPreferences.setMockInitialValues({'syncIntervalMinutes': 5});
    final prefs = await SharedPreferences.getInstance();
    final sync = _ScheduledSync();
    final container = ProviderContainer.test(
      overrides: [
        sessionProvider.overrideWith(_AccountSession.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        syncServiceProvider.overrideWith(() => sync),
      ],
    );
    await container.read(sessionProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SyncScheduler(child: SizedBox.shrink()),
      ),
    );
    expect(sync.starts, 1);
    const interval = Duration(minutes: 5);
    await tester.pump(interval);
    expect(sync.starts, 2);
    final change = tester.binding.handleAppLifecycleStateChanged;
    change(AppLifecycleState.inactive);
    change(AppLifecycleState.hidden);
    change(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 30));
    expect(sync.starts, 2);
    change(AppLifecycleState.hidden);
    change(AppLifecycleState.inactive);
    change(AppLifecycleState.resumed);
    await tester.pump();
    expect(sync.starts, 2);
    await tester.pump(interval);
    expect(sync.starts, 3);
    await container.read(appSettingsProvider.notifier).update((s) => s.copyWith(syncIntervalMinutes: 0));
    await tester.pump(interval);
    expect(sync.starts, 3);
    await container.read(appSettingsProvider.notifier).update((s) => s.copyWith(syncIntervalMinutes: 15));
    await tester.pump(const Duration(minutes: 15));
    expect(sync.starts, 4);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 15));
    expect(sync.starts, 4);
  });
}
