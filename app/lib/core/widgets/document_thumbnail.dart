import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../accounts/session.dart';
import '../api/paperless_client.dart';

/// Disk cache for thumbnails: `<cache>/thumbs/<account>/<doc>-<modified>.img`. A changed `modified`
/// timestamp yields a new file name, so edited documents never show stale previews.
class ThumbnailCache {
  ThumbnailCache._();

  static Directory? _root;

  static Future<Directory> root() async {
    if (_root != null) return _root!;
    final base = await getApplicationCacheDirectory();
    _root = Directory(p.join(base.path, 'thumbs'));
    await _root!.create(recursive: true);
    return _root!;
  }

  static Future<File> fileFor(String accountId, int docId, String version) async {
    final dir = Directory(p.join((await root()).path, accountId));
    await dir.create(recursive: true);
    return File(p.join(dir.path, '$docId-${version.hashCode.toUnsigned(32)}.img'));
  }

  static Future<Directory> _directory(String? accountId) async {
    final base = await root();
    return accountId == null ? base : Directory(p.join(base.path, accountId));
  }

  static Future<int> sizeBytes({String? accountId}) async {
    final dir = await _directory(accountId);
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final e in dir.list(recursive: true)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  static Future<void> clear({String? accountId}) async {
    final dir = await _directory(accountId);
    if (await dir.exists()) await dir.delete(recursive: true);
    if (accountId == null) await dir.create(recursive: true);
  }
}

@immutable
class PaperlessThumbnailProvider extends ImageProvider<PaperlessThumbnailProvider> {
  const PaperlessThumbnailProvider({
    required this.client,
    required this.accountId,
    required this.docId,
    required this.version,
  });

  final PaperlessClient client;
  final String accountId;
  final int docId;
  final String version;

  @override
  Future<PaperlessThumbnailProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<PaperlessThumbnailProvider>(this);

  @override
  ImageStreamCompleter loadImage(PaperlessThumbnailProvider key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final file = await ThumbnailCache.fileFor(accountId, docId, version);
    Uint8List bytes;
    if (await file.exists()) {
      bytes = await file.readAsBytes();
    } else {
      bytes = await client.thumbnail(docId);
      await file.writeAsBytes(bytes, flush: false);
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is PaperlessThumbnailProvider &&
      other.accountId == accountId &&
      other.docId == docId &&
      other.version == version;

  @override
  int get hashCode => Object.hash(accountId, docId, version);
}

/// Rounded document preview with placeholder and error icon.
class DocumentThumbnail extends ConsumerWidget {
  const DocumentThumbnail({
    super.key,
    required this.docId,
    this.version = '',
    this.width = 72,
    this.height = 96,
    this.radius = 12,
  });

  final int docId;

  /// Usually the document's `modified` timestamp.
  final String version;
  final double width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(clientProvider);
    final account = ref.watch(activeAccountProvider);
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: width,
        height: height,
        color: scheme.surfaceContainerHighest,
        child: Image(
          image: PaperlessThumbnailProvider(client: client, accountId: account.id, docId: docId, version: version),
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, sync) => AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: const Duration(milliseconds: 200),
            child: child,
          ),
          errorBuilder: (context, error, stack) =>
              Center(child: Icon(Icons.description_outlined, color: scheme.onSurfaceVariant)),
        ),
      ),
    );
  }
}
