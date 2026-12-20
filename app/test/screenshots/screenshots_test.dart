// Generates the README screenshots from the real app widgets and a fake Paperless server with synthetic demo data.
//
//   PAPERDECK_SCREENSHOTS=1 flutter test test/screenshots --update-goldens
//
// Skipped in normal test runs. See docs/dev/screenshots.md.
import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:paperdeck/app/router.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/storage/cache_db.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/core/accounts/account_store.dart';
import 'package:paperdeck/features/push/push_server_client.dart';
import 'package:paperdeck/features/push/push_server_store.dart';
import 'package:paperdeck/features/upload/add_document_sheet.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_adapter.dart';
import 'demo_data.dart';

final _run = Platform.environment.containsKey('PAPERDECK_SCREENSHOTS');

/// Pixel-like phone: 412 x 915 dp at 2.625 → 1081 x 2402 px.
const _logical = Size(412, 915);
const _dpr = 2.625;

/// Status bar and gesture bar heights in dp. The areas stay empty.
const _statusBar = 30.0;
const _gestureBar = 16.0;

class _MemorySecure implements SecureKeyValue {
  final _values = <String, String>{};
  @override
  Future<String?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, String value) async => _values[key] = value;
  @override
  Future<void> delete(String key) async => _values.remove(key);
}

class _Cache extends Mock implements CacheDb {}

class _Session extends SessionNotifier {
  _Session(this.account, this.client);
  final ServerAccount account;
  final PaperlessClient client;
  @override
  Future<Session> build() async => Session(accounts: [account], active: account, client: client);
}

/// Flutter tests render with the Ahem box font. Load the real Roboto and Material icon fonts of the SDK.
Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? _flutterRootFromExecutable();
  final dir = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> bytes(String name) async => ByteData.sublistView(await File('$dir/$name').readAsBytes());
  final roboto = FontLoader('Roboto')
    ..addFont(bytes('Roboto-Regular.ttf'))
    ..addFont(bytes('Roboto-Medium.ttf'))
    ..addFont(bytes('Roboto-Bold.ttf'));
  await roboto.load();
  final icons = FontLoader('MaterialIcons')..addFont(bytes('MaterialIcons-Regular.otf'));
  await icons.load();
}

/// `<flutter>/bin/cache/artifacts/engine/<platform>/flutter_tester` → `<flutter>`.
String _flutterRootFromExecutable() {
  var dir = File(Platform.resolvedExecutable).parent;
  while (dir.path != dir.parent.path) {
    if (File('${dir.path}/bin/flutter').existsSync() && Directory('${dir.path}/bin/cache').existsSync()) return dir.path;
    dir = dir.parent;
  }
  throw StateError('Flutter SDK not found; set FLUTTER_ROOT');
}

/// Lets real asynchronous work (file system, image decoding) finish while the test clock is faked.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 250));
  }
  await tester.pumpAndSettle();
}

final _boundary = GlobalKey();

Future<void> _pumpApp(
  WidgetTester tester, {
  required bool dark,
  required Directory thumbs,
  String location = Routes.home,
  bool paired = false,
}) async {
  tester.view.physicalSize = _logical * _dpr;
  tester.view.devicePixelRatio = _dpr;
  tester.view.padding = const FakeViewPadding(top: _statusBar * _dpr, bottom: _gestureBar * _dpr);
  tester.view.viewPadding = tester.view.padding;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({'autoSyncOnStart': false});
  final prefs = await SharedPreferences.getInstance();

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

  final adapter = FakeAdapter();
  registerPaperless(adapter);
  final dio = fakeDio(adapter, baseUrl: demoBaseUrl);
  final client = PaperlessClient(baseUrl: demoBaseUrl, token: '', dio: dio, apiVersion: 10);
  addTearDown(client.close);
  const account = ServerAccount(
    id: 'demo',
    baseUrl: demoBaseUrl,
    username: 'anna',
    displayName: 'Familienarchiv',
    apiVersion: 10,
    serverVersion: '3.6.2',
  );

  // Fake push server (notification centre, bell badge, settings card) and the pairing stored in memory.
  final pushAdapter = FakeAdapter();
  registerPushServer(pushAdapter, DateTime.now());
  final pushDio = fakeDio(pushAdapter, baseUrl: 'https://push.example.com/api/v1/');
  final secure = _MemorySecure();
  if (paired) {
    await secure.write(
      'push.demo',
      jsonEncode({
        'url': 'https://push.example.com',
        'token': 'demo',
        'instance': 'demo-instance',
        'device': 'demo-device',
        'transport': 'unifiedpush',
      }),
    );
  }

  final container = ProviderContainer.test(
    retry: (_, _) => null,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      cacheDbProvider.overrideWithValue(cache),
      sessionProvider.overrideWith(() => _Session(account, client)),
      secureKeyValueProvider.overrideWithValue(secure),
      pushClientFactoryProvider.overrideWithValue(
        (c) => PushServerClient(baseUrl: 'https://push.example.com', token: 'demo', dio: pushDio),
      ),
    ],
  );
  addTearDown(container.dispose);

  final router = container.read(routerProvider);
  router.go(location);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          locale: const Locale('de'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          routerConfig: router,
        ),
      ),
    ),
  );
  await _settle(tester);
}

/// Writes `docs/screenshots/<theme>/<name>.png` at the full device pixel ratio.
/// (`matchesGoldenFile` always captures at 1.0, which would give 412 x 915 px images.)
Future<void> _shot(WidgetTester tester, bool dark, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundary));
  final file = File('${_outputDir()}/${dark ? 'dark' : 'light'}/$name.png');
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

/// `docs/screenshots` of the repository, relative to the test file (the test working directory is `app/`).
String _outputDir() => '${Directory.current.path}/../docs/screenshots';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory thumbs;

  setUpAll(() async {
    if (!_run) return;
    await _loadFonts();
    thumbs = await Directory.systemTemp.createTemp('paperdeck-shots');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => thumbs.path,
    );
  });
  tearDownAll(() async {
    if (_run && await thumbs.exists()) await thumbs.delete(recursive: true);
  });

  for (final dark in [true, false]) {
    final theme = dark ? 'dark' : 'light';
    group(theme, () {
      testWidgets('01-dashboard', skip: !_run, (tester) async {
        await _pumpApp(tester, dark: dark, thumbs: thumbs, paired: true);
        await _shot(tester, dark, '01-dashboard');
      });

      testWidgets('02-documents', skip: !_run, (tester) async {
        await _pumpApp(tester, dark: dark, thumbs: thumbs, location: Routes.documents, paired: true);
        await _shot(tester, dark, '02-documents');
      });

      testWidgets('03-quick-edit', skip: !_run, (tester) async {
        await _pumpApp(tester, dark: dark, thumbs: thumbs, location: Routes.documents, paired: true);
        await tester.tap(find.byIcon(Icons.edit_outlined).first);
        await _settle(tester);
        await _shot(tester, dark, '03-quick-edit');
      });

      testWidgets('04-labels', skip: !_run, (tester) async {
        await _pumpApp(tester, dark: dark, thumbs: thumbs, location: Routes.labels, paired: true);
        await _shot(tester, dark, '04-labels');
      });

      testWidgets('05-inbox', skip: !_run, (tester) async {
        await _pumpApp(tester, dark: dark, thumbs: thumbs, location: Routes.inbox, paired: true);
        await _shot(tester, dark, '05-inbox');
      });

      testWidgets('06-notifications', skip: !_run, (tester) async {
        await _pumpApp(tester, dark: dark, thumbs: thumbs, location: Routes.notifications, paired: true);
        await _shot(tester, dark, '06-notifications');
      });

      testWidgets('07-add-document', skip: !_run, (tester) async {
        await _pumpApp(tester, dark: dark, thumbs: thumbs, paired: true);
        final context = tester.element(find.byType(Scaffold).first);
        unawaited(showAddDocumentSheet(context));
        await _settle(tester);
        await _shot(tester, dark, '07-add-document');
      });

      testWidgets('08-settings', skip: !_run, (tester) async {
        await _pumpApp(tester, dark: dark, thumbs: thumbs, location: Routes.settings, paired: true);
        await _shot(tester, dark, '08-settings');
      });
    });
  }
}
