import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;

import '../accounts/session.dart';
import '../api/api_exception.dart';
import '../api/models.dart';

/// A value that may come from the local cache because the server was unreachable.
class Cached<T> {
  const Cached(this.data, {this.fromCache = false, this.updatedAt, this.error});

  final T data;
  final bool fromCache;

  /// When the data was fetched from the server (original time, also when served from cache).
  final DateTime? updatedAt;

  /// The error that forced the cache fallback.
  final ApiException? error;
}

/// Fetches from the server and stores the JSON; on a *network* error serves the last stored copy instead.
/// Other errors (401, 403, 5xx…) are rethrown so the UI can show them.
Future<Cached<T>> cachedFetch<T>(
  Ref ref, {
  required String key,
  required Future<T> Function() fetch,
  required Object? Function(T) encode,
  required T Function(Object?) decode,
}) async {
  final account = ref.watch(activeAccountProvider);
  final db = ref.read(cacheDbProvider);
  try {
    final data = await fetch();
    await db.put(account.id, key, encode(data));
    return Cached(data, updatedAt: DateTime.now());
  } on ApiException catch (e) {
    if (!e.isOfflineError) rethrow;
    final cached = await db.get(account.id, key);
    if (cached == null) rethrow;
    return Cached(decode(cached.value), fromCache: true, updatedAt: cached.updatedAt, error: e);
  }
}

List<Map<String, dynamic>> _maps(Object? v) => (v as List).cast<Map<String, dynamic>>();

final labelsProvider = FutureProvider.family<Cached<List<Label>>, LabelKind>((ref, kind) {
  final client = ref.watch(clientProvider);
  return cachedFetch(
    ref,
    key: 'labels.${kind.endpoint}',
    fetch: () => client.labels(kind),
    encode: (list) => list.map((l) => l.toJson()).toList(),
    decode: (v) => _maps(v).map((j) => Label.fromJson(kind, j)).toList(),
  );
});

final customFieldsProvider = FutureProvider<Cached<List<CustomField>>>((ref) {
  final client = ref.watch(clientProvider);
  return cachedFetch(
    ref,
    key: 'custom_fields',
    fetch: client.customFields,
    encode: (list) => list.map((f) => f.toJson()).toList(),
    decode: (v) => _maps(v).map(CustomField.fromJson).toList(),
  );
});

final statisticsProvider = FutureProvider<Cached<Statistics>>((ref) {
  final client = ref.watch(clientProvider);
  return cachedFetch(
    ref,
    key: 'statistics',
    fetch: client.statistics,
    encode: (s) => s.toJson(),
    decode: (v) => Statistics.fromJson(v! as Map<String, dynamic>),
  );
});

final savedViewsProvider = FutureProvider<Cached<List<SavedView>>>((ref) {
  final client = ref.watch(clientProvider);
  return cachedFetch(
    ref,
    key: 'saved_views',
    fetch: client.savedViews,
    encode: (list) => list.map((v) => v.toJson()).toList(),
    decode: (v) => _maps(v).map(SavedView.fromJson).toList(),
  );
});

/// Id → object maps of every label kind and custom field, for rendering names in lists.
class Lookup {
  const Lookup({
    this.tags = const {},
    this.correspondents = const {},
    this.documentTypes = const {},
    this.storagePaths = const {},
    this.customFields = const {},
  });

  final Map<int, Label> tags;
  final Map<int, Label> correspondents;
  final Map<int, Label> documentTypes;
  final Map<int, Label> storagePaths;
  final Map<int, CustomField> customFields;

  Map<int, Label> of(LabelKind kind) => switch (kind) {
    LabelKind.tag => tags,
    LabelKind.correspondent => correspondents,
    LabelKind.documentType => documentTypes,
    LabelKind.storagePath => storagePaths,
  };

  Set<int> get inboxTagIds => {
    for (final t in tags.values)
      if (t.isInboxTag) t.id,
  };
}

/// Combines all label lists. Missing lists (e.g. no permission) are treated as empty.
final lookupProvider = FutureProvider<Lookup>((ref) async {
  Future<Map<int, Label>> load(LabelKind k) async {
    try {
      final r = await ref.watch(labelsProvider(k).future);
      return {for (final l in r.data) l.id: l};
    } on ApiException catch (e) {
      if (e.kind == ApiErrorKind.forbidden) return {};
      rethrow;
    }
  }

  final results = await Future.wait([
    load(LabelKind.tag),
    load(LabelKind.correspondent),
    load(LabelKind.documentType),
    load(LabelKind.storagePath),
  ]);
  Map<int, CustomField> fields;
  try {
    final f = await ref.watch(customFieldsProvider.future);
    fields = {for (final c in f.data) c.id: c};
  } on ApiException catch (e) {
    if (e.kind != ApiErrorKind.forbidden) rethrow;
    fields = {};
  }
  return Lookup(
    tags: results[0],
    correspondents: results[1],
    documentTypes: results[2],
    storagePaths: results[3],
    customFields: fields,
  );
});

/// Re-fetches every metadata list (after edits or a manual sync).
/// Pass `ref.invalidate` of a [Ref] or [WidgetRef].
void invalidateMetadata(void Function(ProviderOrFamily) invalidate) {
  for (final k in LabelKind.values) {
    invalidate(labelsProvider(k));
  }
  invalidate(customFieldsProvider);
  invalidate(statisticsProvider);
  invalidate(savedViewsProvider);
}
