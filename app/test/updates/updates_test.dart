import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/features/push/push_payload.dart';
import 'package:paperdeck/features/updates/release_info.dart';
import 'package:paperdeck/features/updates/simple_markdown.dart';
import 'package:paperdeck/features/updates/update_installer.dart';
import 'package:paperdeck/features/updates/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_adapter.dart';

Map<String, dynamic> releaseJson({
  String tag = 'v0.1.4',
  bool prerelease = false,
  bool draft = false,
  List<String> names = const [
    'paperdeck-arm64-v8a.apk',
    'paperdeck-armeabi-v7a.apk',
    'paperdeck-x86_64.apk',
    'paperdeck-universal.apk',
    'SHA256SUMS',
  ],
}) => {
  'tag_name': tag,
  'prerelease': prerelease,
  'draft': draft,
  'body': '## New\n- **Fast** thing',
  'published_at': '2026-12-01T10:00:00Z',
  'html_url': 'https://github.com/daschmidt1994/paperdeck/releases/tag/$tag',
  'assets': [
    for (final n in names)
      {
        'name': n,
        'size': 1000,
        'browser_download_url': 'https://github.com/daschmidt1994/paperdeck/releases/download/$tag/$n',
      },
  ],
};

class FakeSource implements ReleaseSource {
  FakeSource(this.json);
  Map<String, dynamic>? json;
  Object? error;
  int calls = 0;

  @override
  Future<Map<String, dynamic>?> latestRelease() async {
    calls++;
    if (error != null) throw error!;
    return json;
  }
}

void main() {
  group('Version', () {
    test('compares numerically', () {
      expect(Version.tryParse('0.1.10')! > Version.tryParse('0.1.9')!, isTrue);
      expect(Version.tryParse('1.0.0')! > Version.tryParse('0.99.99')!, isTrue);
      expect(Version.tryParse('v0.1.3'), Version.tryParse('0.1.3+4'));
    });
    test('rejects junk and flags prereleases', () {
      expect(Version.tryParse('latest'), isNull);
      expect(Version.tryParse('1.2'), isNull);
      expect(Version.tryParse('v1.2.3-rc.1')!.preRelease, isTrue);
      expect(Version.tryParse('1.2.3-rc.1')! > Version.tryParse('1.2.3')!, isFalse);
    });
  });

  group('ReleaseInfo', () {
    test('parses release JSON', () {
      final r = ReleaseInfo.fromJson(releaseJson())!;
      expect(r.version.toString(), '0.1.4');
      expect(r.publishedAt, DateTime.utc(2026, 12, 1, 10));
      expect(r.assets, hasLength(5));
      expect(r.notes, contains('Fast'));
    });
    test('ignores prereleases, drafts and non-semver tags', () {
      expect(ReleaseInfo.fromJson(releaseJson(prerelease: true)), isNull);
      expect(ReleaseInfo.fromJson(releaseJson(draft: true)), isNull);
      expect(ReleaseInfo.fromJson(releaseJson(tag: 'v0.2.0-beta.1')), isNull);
      expect(ReleaseInfo.fromJson(releaseJson(tag: 'nightly')), isNull);
      expect(ReleaseInfo.fromJson('x'), isNull);
    });
    test('selects the APK by ABI preference with universal fallback', () {
      final r = ReleaseInfo.fromJson(releaseJson())!;
      expect(r.apkFor(['arm64-v8a', 'armeabi-v7a'])!.name, 'paperdeck-arm64-v8a.apk');
      expect(r.apkFor(['x86', 'x86_64'])!.name, 'paperdeck-x86_64.apk');
      expect(r.apkFor(['mips'])!.name, 'paperdeck-universal.apk');
      expect(r.apkFor([])!.name, 'paperdeck-universal.apk');
      final noUniversal = ReleaseInfo.fromJson(releaseJson(names: ['paperdeck-arm64-v8a.apk']))!;
      expect(noUniversal.apkFor(['x86']), isNull);
    });
  });

  group('SHA256SUMS', () {
    test('parses sha256sum output', () {
      final hex = 'a' * 64;
      final sums = Sha256Sums.parse(
        '${hex.toUpperCase()}  paperdeck.aab\n${'b' * 64} *paperdeck-universal.apk\nnonsense\n',
      );
      expect(sums['paperdeck.aab'], hex);
      expect(sums['paperdeck-universal.apk'], 'b' * 64);
      expect(sums['missing'], isNull);
    });

    test('accepts the ./name entries written by releases up to 0.1.5', () {
      final sums = Sha256Sums.parse('${'c' * 64}  ./paperdeck-arm64-v8a.apk\n');
      expect(sums['paperdeck-arm64-v8a.apk'], 'c' * 64);
    });
  });

  group('release notes markdown', () {
    test('joins wrapped bullet lines, drops HTML comments and keeps headings', () {
      const notes =
          '## [0.1.5] - 2026-12-20\n\n### Changed\n\n- Notification centre shows titles (looked up live;\n'
          '  falls back to the number when offline).\n- README\n  and guide.\n\nPush image: `x`\n\n'
          '<!-- Release notes generated using configuration in .github/release.yml -->\n';
      expect(SimpleMarkdown.blocks(notes), [
        ('h', 2, '[0.1.5] - 2026-12-20'),
        ('h', 3, 'Changed'),
        ('li', 0, 'Notification centre shows titles (looked up live; falls back to the number when offline).'),
        ('li', 0, 'README and guide.'),
        ('p', 0, 'Push image: `x`'),
      ]);
    });
  });

  group('download', () {
    late Directory tmp;
    late FakeAdapter adapter;
    late UpdateDownloader downloader;
    final bytes = utf8.encode('apk-bytes');
    final good = sha256.convert(bytes).toString();
    final release = ReleaseInfo.fromJson(releaseJson())!;
    final asset = release.assetNamed('paperdeck-universal.apk')!;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('updates_test');
      adapter = FakeAdapter();
      adapter.on(
        'GET',
        '/daschmidt1994/paperdeck/releases/download/v0.1.4/paperdeck-universal.apk',
        (_) => FakeResponse(200, bytes: bytes),
      );
      downloader = UpdateDownloader(dio: Dio()..httpClientAdapter = adapter, cacheDir: () async => tmp);
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    void sums(String body) => adapter.on(
      'GET',
      '/daschmidt1994/paperdeck/releases/download/v0.1.4/SHA256SUMS',
      (_) => FakeResponse(200, bytes: utf8.encode(body)),
    );

    test('verifies and keeps the file', () async {
      sums('$good  paperdeck-universal.apk\n');
      final f = await downloader.download(release, asset, onProgress: (_, _) {});
      expect(f.path, endsWith('updates/paperdeck-universal.apk'));
      expect(await f.readAsBytes(), bytes);
    });
    test('mismatch deletes the file and fails', () async {
      sums('${'0' * 64}  paperdeck-universal.apk\n');
      await expectLater(
        downloader.download(release, asset, onProgress: (_, _) {}),
        throwsA(isA<UpdateException>().having((e) => e.kind, 'kind', UpdateErrorKind.checksumMismatch)),
      );
      expect(Directory('${tmp.path}/updates').listSync(), isEmpty);
    });
    test('missing entry fails', () async {
      sums('$good  other.apk\n');
      await expectLater(
        downloader.download(release, asset, onProgress: (_, _) {}),
        throwsA(isA<UpdateException>().having((e) => e.kind, 'kind', UpdateErrorKind.noChecksum)),
      );
    });
    test('cleanup removes old files', () async {
      sums('$good  paperdeck-universal.apk\n');
      await downloader.download(release, asset, onProgress: (_, _) {});
      await downloader.cleanup();
      expect(Directory('${tmp.path}/updates').existsSync(), isFalse);
    });
  });

  group('UpdateController', () {
    late SharedPreferences prefs;
    late FakeSource source;
    late DateTime now;
    late ProviderContainer container;

    ProviderContainer make() => ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        releaseSourceProvider.overrideWithValue(source),
        currentVersionProvider.overrideWith((ref) async => Version.tryParse('0.1.3')),
        updateClockProvider.overrideWithValue(() => now),
        updatesSupportedProvider.overrideWithValue(true),
      ],
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      source = FakeSource(releaseJson());
      now = DateTime(2026, 12, 20, 12);
      container = make();
      addTearDown(container.dispose);
      await container.read(currentVersionProvider.future);
    });

    test('shouldAutoCheck throttles to 12 hours', () {
      expect(shouldAutoCheck(null, now), isTrue);
      expect(shouldAutoCheck(now.subtract(const Duration(hours: 11, minutes: 59)), now), isFalse);
      expect(shouldAutoCheck(now.subtract(const Duration(hours: 12)), now), isTrue);
      expect(shouldAutoCheck(now.add(const Duration(hours: 1)), now), isTrue);
    });

    test('auto check runs once per 12 h and persists the release', () async {
      final c = container.read(updateControllerProvider.notifier);
      await c.autoCheckIfDue();
      await c.autoCheckIfDue();
      expect(source.calls, 1);
      expect(container.read(availableUpdateProvider)!.version.toString(), '0.1.4');
      now = now.add(const Duration(hours: 13));
      await c.autoCheckIfDue();
      expect(source.calls, 2);

      // A new session starts from the stored release without a request.
      final second = make();
      addTearDown(second.dispose);
      await second.read(currentVersionProvider.future);
      expect(second.read(availableUpdateProvider)!.version.toString(), '0.1.4');
      await second.read(updateControllerProvider.notifier).autoCheckIfDue();
      expect(source.calls, 2);
    });

    test('auto check respects the toggle and swallows errors', () async {
      final c = container.read(updateControllerProvider.notifier);
      await c.setAutoCheck(false);
      await c.autoCheckIfDue();
      expect(source.calls, 0);
      await c.setAutoCheck(true);
      source.error = const UpdateCheckException(UpdateCheckError.rateLimited);
      await c.autoCheckIfDue();
      expect(source.calls, 1);
      expect(container.read(updateControllerProvider).lastCheck, isNull);
    });

    test('manual check reports up to date and errors', () async {
      final c = container.read(updateControllerProvider.notifier);
      source.json = releaseJson(tag: 'v0.1.3');
      expect(await c.checkNow(), UpdateCheckResult.upToDate);
      expect(container.read(availableUpdateProvider), isNull);
      source.error = const UpdateCheckException(UpdateCheckError.rateLimited);
      await expectLater(c.checkNow(), throwsA(isA<UpdateCheckException>()));
      expect(container.read(updateControllerProvider).checking, isFalse);
    });

    test('dismissing hides the banner but not the update', () async {
      await container.read(updateControllerProvider.notifier).checkNow();
      expect(container.read(updateBannerProvider), isNotNull);
      await container.read(updateControllerProvider.notifier).dismiss(container.read(availableUpdateProvider)!);
      expect(container.read(updateBannerProvider), isNull);
      expect(container.read(availableUpdateProvider), isNotNull);
    });
  });

  test('app_update push opens /update without an account', () {
    expect(const PushPayload({'type': 'app_update'}).route({}), '/update');
  });

  group('GithubReleaseSource', () {
    GithubReleaseSource sourceWith(int status, [Object? json]) {
      final adapter = FakeAdapter()
        ..on('GET', '/repos/daschmidt1994/paperdeck/releases/latest', (r) {
          expect(r.options.headers['Accept'], 'application/vnd.github+json');
          return FakeResponse(status, json: json ?? {});
        });
      return GithubReleaseSource(
        dio: Dio(
          BaseOptions(
            baseUrl: 'https://api.github.com',
            validateStatus: (_) => true,
            headers: {'Accept': 'application/vnd.github+json'},
          ),
        )..httpClientAdapter = adapter,
      );
    }

    test('maps statuses', () async {
      expect((await sourceWith(200, releaseJson()).latestRelease())!['tag_name'], 'v0.1.4');
      expect(await sourceWith(404).latestRelease(), isNull);
      for (final s in [403, 429]) {
        await expectLater(
          sourceWith(s).latestRelease(),
          throwsA(isA<UpdateCheckException>().having((e) => e.kind, 'kind', UpdateCheckError.rateLimited)),
        );
      }
      await expectLater(sourceWith(500).latestRelease(), throwsA(isA<UpdateCheckException>()));
    });
  });
}
