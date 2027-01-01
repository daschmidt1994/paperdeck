import 'dart:io';

import 'package:path/path.dart' as p;

/// Downloads and thumbnails handed to other apps: `cache/provider/<account>/`.
Directory providerCacheDirectory(Directory cache, String accountId) =>
    Directory(p.join(cache.path, 'provider', accountId));

/// What a document id of the Android documents provider points to. The names are part of the id scheme and of the
/// channel contract with `PaperdeckDocumentsProvider.kt` (which names the fixed folders): do not rename them, other
/// apps keep such ids.
enum ProviderNode {
  root,
  recent,
  inbox,
  offline,
  tags,
  correspondents,
  types,
  views,
  tag(hasItem: true),
  correspondent(hasItem: true),
  type(hasItem: true),
  view(hasItem: true),
  doc(hasItem: true);

  const ProviderNode({this.hasItem = false});

  /// Followed by a Paperless id.
  final bool hasItem;
}

/// `<accountId>/<node>` for fixed folders, `<accountId>/<node>/<id>` for labels, saved views and documents,
/// e.g. `<accountId>/root`, `<accountId>/tag/7`, `<accountId>/doc/42`.
class ProviderId {
  const ProviderId(this.accountId, this.node, [this.item]);

  final String accountId;
  final ProviderNode node;

  /// Set exactly when [ProviderNode.hasItem].
  final int? item;

  static final _pattern = RegExp(r'^([A-Za-z0-9_-]{1,64})/([a-z]{1,20})(?:/([1-9][0-9]{0,9}))?$');

  /// Null for anything this app would not have produced itself. Ids come from other apps.
  static ProviderId? parse(String raw) {
    final match = _pattern.firstMatch(raw);
    if (match == null) return null;
    final node = ProviderNode.values.asNameMap()[match[2]];
    final item = match[3] == null ? null : int.parse(match[3]!);
    if (node == null || node.hasItem != (item != null)) return null;
    return ProviderId(match[1]!, node, item);
  }

  @override
  String toString() => item == null ? '$accountId/${node.name}' : '$accountId/${node.name}/$item';
}
