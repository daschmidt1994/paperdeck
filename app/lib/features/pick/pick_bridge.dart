import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// "Pick from Paperdeck": another app's file chooser asked for a document (Android `GET_CONTENT`, answered by
/// `PickActivity`). Android only: iOS has no equivalent short of a File Provider extension, which the app does not
/// have, so there the request is always null.
class PickRequest {
  const PickRequest({this.mimeTypes = const ['*/*'], this.allowMultiple = false});

  /// What the caller can read, e.g. `application/pdf`, `image/*`, `*/*`.
  final List<String> mimeTypes;
  final bool allowMultiple;

  bool accepts(String mimeType) {
    final mime = mimeType.toLowerCase();
    return mimeTypes.any((raw) {
      final pattern = raw.toLowerCase();
      if (pattern == '*/*' || pattern == '*' || pattern == mime) return true;
      return pattern.endsWith('/*') && mime.startsWith(pattern.substring(0, pattern.length - 1));
    });
  }

  bool get acceptsEverything => mimeTypes.any((type) => type == '*/*' || type == '*');

  static PickRequest? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final types = raw['mimeTypes'];
    final mimeTypes = types is List ? types.whereType<String>().where((t) => t.isNotEmpty).toList() : <String>[];
    return PickRequest(
      mimeTypes: mimeTypes.isEmpty ? const ['*/*'] : mimeTypes,
      allowMultiple: raw['allowMultiple'] == true,
    );
  }
}

/// A file in `cache/picked/` that is handed to the calling app.
class PickedFile {
  const PickedFile({required this.path, required this.name, required this.mimeType});
  final String path;
  final String name;
  final String mimeType;
}

abstract class PickBridge {
  /// Null when the app was not opened to pick a document.
  Future<PickRequest?> request();

  /// Returns the files to the caller and closes the activity.
  Future<void> finish(List<PickedFile> files);

  /// Closes the activity without a result.
  Future<void> cancel();
}

class ChannelPickBridge implements PickBridge {
  const ChannelPickBridge([this._channel = const MethodChannel('paperdeck/pick')]);
  final MethodChannel _channel;

  @override
  Future<PickRequest?> request() async {
    try {
      return PickRequest.fromMap(await _channel.invokeMethod<Object?>('getRequest'));
    } on MissingPluginException {
      return null; // MainActivity and tests have no pick channel.
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<void> finish(List<PickedFile> files) => _channel.invokeMethod<void>('finish', {
    'paths': [for (final file in files) file.path],
    'names': [for (final file in files) file.name],
    'mimeTypes': [for (final file in files) file.mimeType],
  });

  @override
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}

final pickBridgeProvider = Provider<PickBridge>((ref) => const ChannelPickBridge());

/// Fixed for the lifetime of the Flutter engine; `main()` overrides it from [PickBridge.request].
final pickRequestProvider = Provider<PickRequest?>((ref) => null);

/// Only Android can open the app as a file chooser.
Future<PickRequest?> initialPickRequest([PickBridge bridge = const ChannelPickBridge()]) async =>
    defaultTargetPlatform == TargetPlatform.android ? bridge.request() : null;
