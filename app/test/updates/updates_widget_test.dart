import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/updates/release_info.dart';
import 'package:paperdeck/features/updates/update_banner.dart';
import 'package:paperdeck/features/updates/update_installer.dart';
import 'package:paperdeck/features/updates/update_screen.dart';
import 'package:paperdeck/features/updates/update_service.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'updates_test.dart' show FakeSource, releaseJson;

class FakeInstaller implements UpdateInstaller {
  bool allowed = true;
  final installed = <String>[];
  @override
  Future<List<String>> abis() async => ['arm64-v8a'];
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openInstallSettings() async {}
  @override
  Future<void> install(String path) async => installed.add(path);
}

class FakeDownloader extends UpdateDownloader {
  FakeDownloader(this.file);
  final File file;
  ReleaseAsset? requested;
  @override
  Future<File> download(
    ReleaseInfo release,
    ReleaseAsset asset, {
    required void Function(int, int) onProgress,
    cancelToken,
  }) async {
    requested = asset;
    onProgress(1, 2);
    return file;
  }
}

void main() {
  late SharedPreferences prefs;
  late FakeInstaller installer;
  late FakeDownloader downloader;

  Future<void> pump(WidgetTester tester, Widget child, {Map<String, dynamic>? release}) async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    installer = FakeInstaller();
    downloader = FakeDownloader(File('/tmp/updates/paperdeck-arm64-v8a.apk'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          releaseSourceProvider.overrideWithValue(FakeSource(release)),
          currentVersionProvider.overrideWith((ref) async => Version.tryParse('0.1.3')),
          updatesSupportedProvider.overrideWithValue(true),
          updateInstallerProvider.overrideWithValue(installer),
          updateDownloaderProvider.overrideWithValue(downloader),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('banner shows for a newer release and can be dismissed', (tester) async {
    await pump(tester, const UpdateBanner(), release: releaseJson());
    expect(find.text('Update to 0.1.4 available'), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(UpdateBanner)));
    await container.read(updateControllerProvider.notifier).checkNow();
    await tester.pumpAndSettle();
    expect(find.text('Update to 0.1.4 available'), findsOneWidget);
    expect(find.text('View'), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Update to 0.1.4 available'), findsNothing);
  });

  testWidgets('banner stays hidden when the release is not newer', (tester) async {
    await pump(tester, const UpdateBanner(), release: releaseJson(tag: 'v0.1.3'));
    final container = ProviderScope.containerOf(tester.element(find.byType(UpdateBanner)));
    await container.read(updateControllerProvider.notifier).checkNow();
    await tester.pumpAndSettle();
    expect(find.textContaining('available'), findsNothing);
  });

  testWidgets('update screen shows details and installs the verified APK', (tester) async {
    await pump(tester, const UpdateScreen(), release: releaseJson());
    final container = ProviderScope.containerOf(tester.element(find.byType(UpdateScreen)));
    await container.read(updateControllerProvider.notifier).checkNow();
    await tester.pumpAndSettle();
    expect(find.text('Version 0.1.4'), findsOneWidget);
    expect(find.textContaining('Download size: 1000 B'), findsOneWidget);
    expect(find.text('Fast'), findsNothing); // bold span lives inside a rich text
    expect(find.textContaining('Fast', findRichText: true), findsOneWidget);
    expect(find.text('View on GitHub'), findsOneWidget);

    await tester.tap(find.text('Download and install'));
    await tester.pumpAndSettle();
    expect(downloader.requested!.name, 'paperdeck-arm64-v8a.apk');
    expect(installer.installed, ['/tmp/updates/paperdeck-arm64-v8a.apk']);
    expect(find.text('Starting installation…'), findsOneWidget);
  });

  testWidgets('missing install permission waits and continues on resume', (tester) async {
    await pump(tester, const UpdateScreen(), release: releaseJson());
    final container = ProviderScope.containerOf(tester.element(find.byType(UpdateScreen)));
    await container.read(updateControllerProvider.notifier).checkNow();
    await tester.pumpAndSettle();
    installer.allowed = false;
    await tester.tap(find.text('Download and install'));
    await tester.pumpAndSettle();
    expect(find.text('Allow installing updates'), findsOneWidget);
    expect(installer.installed, isEmpty);

    installer.allowed = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(installer.installed, hasLength(1));
  });

  testWidgets('update screen checks GitHub itself when opened (e.g. from the update push)', (tester) async {
    await pump(tester, const UpdateScreen(), release: releaseJson());
    await tester.pumpAndSettle();
    expect(find.text('Version 0.1.4'), findsOneWidget);
  });

  testWidgets('update screen without a newer release shows the up-to-date state', (tester) async {
    await pump(tester, const UpdateScreen());
    expect(find.text('No update available'), findsOneWidget);
  });
}
