import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;

import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/accounts/session.dart';

/// Sort order for labels within a kind.
enum LabelSort { nameAsc, nameDesc, documentCountDesc, documentCountAsc }

/// Label form data used by the create/edit dialog.
class LabelFormData {
  const LabelFormData({
    this.kind,
    this.name = '',
    this.match = '',
    this.matchingAlgorithm = MatchingAlgorithm.auto,
    this.isInsensitive = true,
    this.color = '#a6cee3',
    this.isInboxTag = false,
    this.parent,
    this.path = '',
  });

  final LabelKind? kind;
  final String name;
  final String match;
  final MatchingAlgorithm matchingAlgorithm;
  final bool isInsensitive;
  final String color;
  final bool isInboxTag;
  final int? parent;
  final String path;

  LabelFormData copyWith({
    String? name,
    String? match,
    MatchingAlgorithm? matchingAlgorithm,
    bool? isInsensitive,
    String? color,
    bool? isInboxTag,
    int? parent,
    String? path,
  }) => LabelFormData(
    kind: kind,
    name: name ?? this.name,
    match: match ?? this.match,
    matchingAlgorithm: matchingAlgorithm ?? this.matchingAlgorithm,
    isInsensitive: isInsensitive ?? this.isInsensitive,
    color: color ?? this.color,
    isInboxTag: isInboxTag ?? this.isInboxTag,
    parent: parent ?? this.parent,
    path: path ?? this.path,
  );

  /// Returns null if the form is invalid, otherwise the Label to write.
  Label? toLabel(LabelKind kind) {
    if (name.trim().isEmpty) return null;
    if (kind == LabelKind.storagePath && path.trim().isEmpty) return null;
    if (kind == LabelKind.tag && color.trim().isEmpty) return null;
    // Match text is required for all algorithms except none/auto.
    if (match.trim().isEmpty &&
        matchingAlgorithm != MatchingAlgorithm.none &&
        matchingAlgorithm != MatchingAlgorithm.auto) {
      return null;
    }
    return Label(
      kind: kind,
      id: 0,
      name: name.trim(),
      match: match.trim(),
      matchingAlgorithm: matchingAlgorithm,
      isInsensitive: isInsensitive,
      color: kind == LabelKind.tag ? color : null,
      isInboxTag: kind == LabelKind.tag ? isInboxTag : false,
      parent: kind == LabelKind.tag ? parent : null,
      path: kind == LabelKind.storagePath ? path : null,
    );
  }

  /// Validate the form and return error messages per field (empty = valid).
  Map<String, String?> validate() {
    final errors = <String, String?>{};
    if (kind == null) {
      errors['kind'] = 'Invalid';
      return errors;
    }
    if (name.trim().isEmpty) errors['name'] = 'labelsValidationNameRequired';
    if (name.length > 128) errors['name'] = 'labelsValidationNameTooLong';
    if (kind == LabelKind.storagePath) {
      if (path.trim().isEmpty) errors['path'] = 'labelsValidationPathRequired';
      if (path.length > 256) errors['path'] = 'labelsValidationPathTooLong';
    }
    if (kind == LabelKind.tag) {
      if (color.trim().isEmpty) errors['color'] = 'labelsValidationColorInvalid';
      if (!color.trim().isEmpty && !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color.trim())) {
        errors['color'] = 'labelsValidationColorInvalid';
      }
    }
    if (match.trim().isEmpty &&
        matchingAlgorithm != MatchingAlgorithm.none &&
        matchingAlgorithm != MatchingAlgorithm.auto) {
      errors['match'] = 'labelsValidationMatchRequired';
    }
    if (match.length > 256) errors['match'] = 'labelsValidationMatchTooLong';
    return errors;
  }
}

/// Parses a hex color string. Returns null if invalid.
String? parseColorHex(String? input) {
  if (input == null || input.trim().isEmpty) return null;
  final v = input.trim().replaceFirst('#', '');
  if (v.length != 6) return null;
  if (int.tryParse(v, radix: 16) == null) return null;
  return '#$v';
}

/// Preset color palette for tag colors.
const List<String> kTagColorPalette = [
  '#a6cee3', '#1f78b4', '#b2df8a', '#33a02c', '#fb9a99', '#e31a1c',
  '#fdbf6f', '#ff7f00', '#cab2d6', '#6a3d9a', '#ffff99', '#b15928',
  '#8dd3c7', '#000000', '#ffffff', '#e5e5e5',
];

/// Sorts a list of labels by the given criteria.
List<Label> sortLabels(List<Label> labels, LabelSort sort) {
  final sorted = List<Label>.from(labels);
  switch (sort) {
    case LabelSort.nameAsc:
      sorted.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    case LabelSort.nameDesc:
      sorted.sort((a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()));
    case LabelSort.documentCountDesc:
      sorted.sort((a, b) {
        final cmp = b.documentCount.compareTo(a.documentCount);
        if (cmp != 0) return cmp;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    case LabelSort.documentCountAsc:
      sorted.sort((a, b) {
        final cmp = a.documentCount.compareTo(b.documentCount);
        if (cmp != 0) return cmp;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }
  return sorted;
}

/// Labels provider family: caches labels per kind.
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

/// Custom fields provider.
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

/// Statistics provider.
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

/// Lookup of all labels + custom fields.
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

  Set<int> get inboxTagIds {
    final ids = <int>[];
    for (final t in tags.values) {
      if (t.isInboxTag) ids.add(t.id);
    }
    return ids.toSet();
  }
}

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

/// Inbox count: documents in inbox (from statistics).
final inboxCountProvider = FutureProvider<int>((ref) async {
  final stats = await ref.watch(statisticsProvider.future);
  return stats.data.documentsInbox ?? 0;
});

/// Re-fetches every metadata list (after edits or a manual sync).
void invalidateMetadata(void Function(ProviderOrFamily) invalidate) {
  for (final k in LabelKind.values) {
    invalidate(labelsProvider(k));
  }
  invalidate(customFieldsProvider);
  invalidate(statisticsProvider);
}

List<Map<String, dynamic>> _maps(Object? v) => (v as List).cast<Map<String, dynamic>>();
