import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/features/push/push_payload.dart';
import 'package:paperdeck/features/updates/release_info.dart';
import 'package:paperdeck/features/updates/update_notification.dart';
import 'package:paperdeck/features/updates/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeSource implements ReleaseSource {
  String tag = 'v0.1.15';

  @override
  Future<Map<String, dynamic>?> latestRelease() async => {'tag_name': tag, 'body': '- New'};
}

class FakeNotifications implements UpdateNotifications {
  bool allowed = true;
  final shown = <String>[];
  int cleared = 0;

  @override
  Future<bool> canNotify() async => allowed;

  @override
  Future<void> show(ReleaseInfo release) async => shown.add('${release.version}');

  @override
  Future<void> clear() async => cleared++;
}

void main() {
  late FakeSource source;
  late FakeNotifications notifications;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    source = FakeSource();
    notifications = FakeNotifications();
  });

  Future<UpdateController> start({bool supported = true, String installed = '0.1.14'}) async {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        releaseSourceProvider.overrideWithValue(source),
        updateNotificationsProvider.overrideWithValue(notifications),
        updatesSupportedProvider.overrideWithValue(supported),
        currentVersionProvider.overrideWith((ref) => Version.tryParse(installed)),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(updateControllerProvider.notifier);
    await controller.checkNow();
    return controller;
  }

  test('notifies once per version, also across restarts', () async {
    var c = await start();
    await c.notifyIfNew();
    await c.notifyIfNew();
    c = await start();
    await c.notifyIfNew();
    expect(notifications.shown, ['0.1.15']);
    source.tag = 'v0.1.16';
    c = await start();
    await c.notifyIfNew();
    expect(notifications.shown, ['0.1.15', '0.1.16']);
  });

  test('silent when dismissed, switched off, unsupported, installed or already seen', () async {
    var c = await start(supported: false);
    await c.notifyIfNew();
    c = await start();
    await c.setAutoCheck(false);
    await c.notifyIfNew();
    await c.setAutoCheck(true);
    c = await start(installed: '0.1.15');
    await c.notifyIfNew();
    c = await start();
    await c.dismiss(ReleaseInfo.fromJson(await source.latestRelease())!);
    await c.notifyIfNew();
    source.tag = 'v0.1.16';
    c = await start();
    await c.markSeen(ReleaseInfo.fromJson(await source.latestRelease())!);
    await c.notifyIfNew();
    expect(notifications.shown, isEmpty);
  });

  test('without permission the release is announced later', () async {
    notifications.allowed = false;
    final c = await start();
    await c.notifyIfNew();
    expect(notifications.shown, isEmpty);
    notifications.allowed = true;
    await c.notifyIfNew();
    expect(notifications.shown, ['0.1.15']);
  });

  test('installing the announced version removes the notification', () async {
    await (await start()).notifyIfNew();
    await (await start(installed: '0.1.15')).notifyIfNew();
    expect(notifications.cleared, 1);
  });

  test('release note excerpt drops markup and is short', () {
    expect(
      releaseExcerpt('## New\n\n- **Fast** [search](https://example.com)\n- `two`\n3\n4\n5\n6'),
      'New\n• Fast search\n• two\n3\n4',
    );
    expect(releaseExcerpt('x' * 500), hasLength(401));
    expect(releaseExcerpt('  \n'), isEmpty);
  });

  test('server app_update pushes use the updates category', () {
    expect(const PushPayload({'type': 'app_update'}).category, PushCategory.updates);
  });
}
