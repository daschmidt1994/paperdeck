import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/accounts/session.dart';
import '../../core/widgets/common.dart';
import '../widget/widget_launch.dart';
import 'add_document_sheet.dart';
import 'upload_queue.dart';

/// One file another app shared with Paperdeck, already copied into the app cache by `MainActivity`.
class SharedFile {
  const SharedFile({required this.path, required this.name, required this.batch});
  final String path;
  final String name;

  /// Cache directory of the share it came with; removed once the upload has read the files.
  final String batch;

  static SharedFile? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final path = raw['path'], name = raw['name'], batch = raw['batch'];
    if (path is! String || name is! String || batch is! String || path.isEmpty || name.isEmpty) return null;
    return SharedFile(path: path, name: name, batch: batch);
  }
}

/// Parses one batch as sent over the `paperdeck/share` channel; malformed entries are dropped.
List<SharedFile> parseSharedBatch(Object? raw) =>
    raw is List ? [for (final entry in raw) ?SharedFile.fromMap(entry)] : const [];

/// Link to the Android share target ("Share" → Paperdeck in other apps).
abstract class ShareBridge {
  /// Shares: the ones that arrived before Dart listened (cold start) first, then every later one.
  Stream<List<SharedFile>> get shares;

  /// Deletes the cached copy of a share.
  Future<void> discard(String batch);
}

class ChannelShareBridge implements ShareBridge {
  ChannelShareBridge([this._channel = const MethodChannel('paperdeck/share')]);
  final MethodChannel _channel;

  @override
  Stream<List<SharedFile>> get shares {
    late final StreamController<List<SharedFile>> controller;
    controller = StreamController<List<SharedFile>>(
      onListen: () async {
        _channel.setMethodCallHandler((call) async {
          if (call.method == 'shared') {
            final batch = parseSharedBatch(call.arguments);
            if (batch.isNotEmpty && !controller.isClosed) controller.add(batch);
          }
        });
        try {
          final pending = await _channel.invokeMethod<List<Object?>>('takePending') ?? const [];
          for (final raw in pending) {
            final batch = parseSharedBatch(raw);
            if (batch.isNotEmpty && !controller.isClosed) controller.add(batch);
          }
        } on MissingPluginException {
          // Engine without MainActivity (tests, background isolate): no share target.
        } on PlatformException {
          // Same: nothing to take.
        }
      },
      onCancel: () => _channel.setMethodCallHandler(null),
    );
    return controller.stream;
  }

  @override
  Future<void> discard(String batch) async {
    try {
      await _channel.invokeMethod<void>('discard', batch);
    } on MissingPluginException {
      // Nothing to clean up without the native side.
    } on PlatformException {
      // The cache is pruned after a day anyway.
    }
  }
}

class NoShareBridge implements ShareBridge {
  const NoShareBridge();

  @override
  Stream<List<SharedFile>> get shares => const Stream.empty();

  @override
  Future<void> discard(String batch) async {}
}

final shareBridgeProvider = Provider<ShareBridge>(
  (ref) => defaultTargetPlatform == TargetPlatform.android ? ChannelShareBridge() : const NoShareBridge(),
);

/// Turns shared files into upload files that read the cached copy lazily.
List<UploadFile> uploadFilesForShare(List<SharedFile> batch) => [
  for (final file in batch) UploadFile(file.name, () => File(file.path).readAsBytes()),
];

/// Handles shares on cold and warm start: waits for the stored session and the app lock, then runs the same
/// metadata form + upload as a picked file, for the active account. Without a login the share is dropped
/// (the router shows the login screen) and its cached copy deleted.
final shareIntakeProvider = Provider<void>((ref) {
  final bridge = ref.watch(shareBridgeProvider);
  final subscription = bridge.shares.listen((batch) => unawaited(_handle(ref, bridge, batch)), onError: (Object _) {});
  ref.onDispose(subscription.cancel);
});

Future<void> _handle(Ref ref, ShareBridge bridge, List<SharedFile> batch) async {
  final dirs = {for (final file in batch) file.batch};
  void discard() {
    for (final dir in dirs) {
      unawaited(bridge.discard(dir));
    }
  }

  try {
    final session = await ref.read(sessionProvider.future);
    if (!ref.mounted) return discard();
    if (!session.isLoggedIn) {
      final context = await rootContext(ref);
      if (context != null && context.mounted) showSnack(context, context.l10n.shareNeedsLogin);
      return discard();
    }
    await untilUnlocked(ref);
    if (!ref.mounted) return discard();
    final context = await rootContext(ref);
    if (context == null || !context.mounted) return discard();
    await uploadFilesFrom(context, uploadFilesForShare(batch), onSubmitted: discard, onAbandoned: discard);
  } catch (_) {
    discard();
  }
}
