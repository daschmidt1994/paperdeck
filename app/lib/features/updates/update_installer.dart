import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'release_info.dart';

enum UpdateErrorKind { noAsset, noChecksum, checksumMismatch, network, installFailed }

class UpdateException implements Exception {
  const UpdateException(this.kind);
  final UpdateErrorKind kind;

  @override
  String toString() => 'UpdateException($kind)';
}

/// Native side of the updater (`MainActivity.kt`, channel `paperdeck/updater`). Faked in tests.
abstract class UpdateInstaller {
  /// `Build.SUPPORTED_ABIS`, most preferred first.
  Future<List<String>> abis();
  Future<bool> canInstall();
  Future<void> openInstallSettings();
  Future<void> install(String path);
}

class ChannelUpdateInstaller implements UpdateInstaller {
  static const _channel = MethodChannel('paperdeck/updater');

  @override
  Future<List<String>> abis() async => (await _channel.invokeListMethod<String>('abis')) ?? const [];

  @override
  Future<bool> canInstall() async => (await _channel.invokeMethod<bool>('canInstall')) ?? false;

  @override
  Future<void> openInstallSettings() => _channel.invokeMethod<void>('openInstallSettings');

  @override
  Future<void> install(String path) async {
    try {
      await _channel.invokeMethod<void>('install', path);
    } on PlatformException {
      throw const UpdateException(UpdateErrorKind.installFailed);
    }
  }
}

final updateInstallerProvider = Provider<UpdateInstaller>((ref) => ChannelUpdateInstaller());

/// Subdirectory of the cache dir that `res/xml/update_paths.xml` exposes through the FileProvider.
const updatesCacheDir = 'updates';

/// Downloads a release APK and verifies it against the release's `SHA256SUMS`.
class UpdateDownloader {
  UpdateDownloader({Dio? dio, Future<Directory> Function()? cacheDir})
    : _dio =
          dio ??
          Dio(BaseOptions(connectTimeout: const Duration(seconds: 15), receiveTimeout: const Duration(minutes: 2))),
      _cacheDir = cacheDir ?? getTemporaryDirectory;

  final Dio _dio;
  final Future<Directory> Function() _cacheDir;

  Future<Directory> _dir() async {
    final dir = Directory(p.join((await _cacheDir()).path, updatesCacheDir));
    await dir.create(recursive: true);
    return dir;
  }

  /// Removes APKs from earlier downloads.
  Future<void> cleanup() async {
    final dir = Directory(p.join((await _cacheDir()).path, updatesCacheDir));
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Downloads [asset], returns the verified file. Throws [UpdateException]; a cancelled download throws
  /// [DioException] with `DioExceptionType.cancel`.
  Future<File> download(
    ReleaseInfo release,
    ReleaseAsset asset, {
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final sumsAsset = release.assetNamed(sha256SumsAsset);
    if (sumsAsset == null) throw const UpdateException(UpdateErrorKind.noChecksum);
    final String sumsText;
    try {
      final r = await _dio.getUri<String>(
        sumsAsset.url,
        options: Options(responseType: ResponseType.plain),
        cancelToken: cancelToken,
      );
      sumsText = r.data ?? '';
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      throw const UpdateException(UpdateErrorKind.network);
    }
    final expected = Sha256Sums.parse(sumsText)[asset.name];
    if (expected == null) throw const UpdateException(UpdateErrorKind.noChecksum);

    final dir = await _dir();
    final name = p.basename(asset.name);
    final part = File(p.join(dir.path, '$name.part'));
    try {
      await _dio.downloadUri(
        asset.url,
        part.path,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) => onProgress(received, total > 0 ? total : asset.size),
      );
    } on DioException catch (e) {
      await _quietDelete(part);
      if (CancelToken.isCancel(e)) rethrow;
      throw const UpdateException(UpdateErrorKind.network);
    }
    if (!await verifySha256(part, expected)) {
      await _quietDelete(part);
      throw const UpdateException(UpdateErrorKind.checksumMismatch);
    }
    return part.rename(p.join(dir.path, name));
  }

  Future<void> _quietDelete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // Best effort; the directory is wiped on the next start.
    }
  }
}

/// True when the SHA-256 of [file] equals [expectedHex] (case-insensitive).
Future<bool> verifySha256(File file, String expectedHex) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString() == expectedHex.toLowerCase();
}

final updateDownloaderProvider = Provider<UpdateDownloader>((ref) => UpdateDownloader());

enum InstallPhase { idle, downloading, needsPermission, installing, error }

class InstallState {
  const InstallState({this.phase = InstallPhase.idle, this.progress, this.error, this.file});

  final InstallPhase phase;

  /// 0..1 while downloading; null when the total size is unknown.
  final double? progress;
  final UpdateErrorKind? error;
  final File? file;

  bool get busy => phase == InstallPhase.downloading;
}

class InstallController extends Notifier<InstallState> {
  CancelToken? _cancel;

  @override
  InstallState build() => const InstallState();

  Future<void> start(ReleaseInfo release) async {
    if (state.busy) return;
    final installer = ref.read(updateInstallerProvider);
    state = const InstallState(phase: InstallPhase.downloading);
    try {
      final asset = release.apkFor(await installer.abis());
      if (asset == null) throw const UpdateException(UpdateErrorKind.noAsset);
      final cancel = _cancel = CancelToken();
      final file = await ref
          .read(updateDownloaderProvider)
          .download(
            release,
            asset,
            cancelToken: cancel,
            onProgress: (received, total) =>
                state = InstallState(phase: InstallPhase.downloading, progress: total > 0 ? received / total : null),
          );
      await _install(file);
    } on UpdateException catch (e) {
      state = InstallState(phase: InstallPhase.error, error: e.kind);
    } on DioException catch (e) {
      state = CancelToken.isCancel(e)
          ? const InstallState()
          : const InstallState(phase: InstallPhase.error, error: UpdateErrorKind.network);
    } on PlatformException {
      state = const InstallState(phase: InstallPhase.error, error: UpdateErrorKind.installFailed);
    }
  }

  void cancel() => _cancel?.cancel();

  /// Called when the app resumes: continue after the user granted "install unknown apps".
  Future<void> resume() async {
    final file = state.file;
    if (state.phase != InstallPhase.needsPermission || file == null) return;
    if (await ref.read(updateInstallerProvider).canInstall()) await _tryInstall(file);
  }

  Future<void> openSettings() => ref.read(updateInstallerProvider).openInstallSettings();

  /// Installs the already downloaded and verified file again (e.g. the user dismissed the system dialog).
  Future<void> installAgain() async {
    final file = state.file;
    if (file != null) await _tryInstall(file);
  }

  Future<void> _tryInstall(File file) async {
    try {
      await _install(file);
    } on UpdateException catch (e) {
      state = InstallState(phase: InstallPhase.error, error: e.kind, file: file);
    } on PlatformException {
      state = InstallState(phase: InstallPhase.error, error: UpdateErrorKind.installFailed, file: file);
    }
  }

  Future<void> _install(File file) async {
    final installer = ref.read(updateInstallerProvider);
    if (!await installer.canInstall()) {
      state = InstallState(phase: InstallPhase.needsPermission, file: file);
      return;
    }
    state = InstallState(phase: InstallPhase.installing, file: file);
    await installer.install(file.path);
  }
}

final installControllerProvider = NotifierProvider<InstallController, InstallState>(InstallController.new);
