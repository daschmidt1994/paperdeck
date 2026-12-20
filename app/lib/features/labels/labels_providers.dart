import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../l10n/gen/app_localizations.dart';
import '../inbox/inbox_providers.dart';

void invalidateLabels(WidgetRef ref, LabelKind? kind) {
  if (kind == null) {
    ref.invalidate(customFieldsProvider);
  } else {
    ref.invalidate(labelsProvider(kind));
    if (kind == LabelKind.tag) ref.invalidate(inboxProvider);
  }
  ref.invalidate(lookupProvider);
  ref.invalidate(statisticsProvider);
}

String? parseColorHex(String? input) {
  final match = RegExp(r'^#?([a-fA-F0-9]{6})$').firstMatch(input?.trim() ?? '');
  return match == null ? null : '#${match[1]!.toLowerCase()}';
}

const kTagColorPalette = [
  '#a6cee3',
  '#1f78b4',
  '#b2df8a',
  '#33a02c',
  '#fb9a99',
  '#e31a1c',
  '#fdbf6f',
  '#ff7f00',
  '#cab2d6',
  '#6a3d9a',
  '#ffff99',
  '#b15928',
  '#8dd3c7',
  '#000000',
  '#ffffff',
  '#e5e5e5',
];

String? validateName(AppLocalizations l, String name) {
  if (name.trim().isEmpty) return l.labelsValidationNameRequired;
  return name.trim().runes.length > 128 ? l.labelsValidationNameTooLong : null;
}

bool usesMatch(MatchingAlgorithm algorithm) =>
    algorithm != MatchingAlgorithm.none && algorithm != MatchingAlgorithm.auto;

Map<String, String> validateLabel(AppLocalizations l, Label label) => {
  'name': ?validateName(l, label.name),
  if (label.kind == LabelKind.tag && parseColorHex(label.color) == null) 'color': l.labelsValidationColorInvalid,
  if (label.kind == LabelKind.storagePath && (label.path ?? '').trim().isEmpty) 'path': l.labelsValidationPathRequired,
  if (usesMatch(label.matchingAlgorithm))
    if (label.match.trim().isEmpty)
      'match': l.labelsValidationMatchRequired
    else if (label.match.runes.length > 256)
      'match': l.labelsValidationMatchTooLong,
};

/// Exclude the tag itself and every descendant, including indirect children.
List<Label> parentCandidates(List<Label> tags, int? editing) {
  final parents = {for (final tag in tags) tag.id: tag.parent};
  return tags.where((tag) {
    final visited = <int>{};
    int? id = tag.id;
    while (id != null) {
      if (id == editing || !visited.add(id)) return false;
      id = parents[id];
    }
    return true;
  }).toList();
}

extension FieldPresentation on CustomFieldType {
  (String, IconData) display(AppLocalizations l) => switch (this) {
    CustomFieldType.string => (l.labelsCustomFieldString, Icons.short_text),
    CustomFieldType.url => (l.labelsCustomFieldUrl, Icons.link),
    CustomFieldType.date => (l.labelsCustomFieldDate, Icons.calendar_today_outlined),
    CustomFieldType.boolean => (l.labelsCustomFieldBoolean, Icons.toggle_on_outlined),
    CustomFieldType.integer => (l.labelsCustomFieldInteger, Icons.numbers),
    CustomFieldType.float => (l.labelsCustomFieldFloat, Icons.calculate_outlined),
    CustomFieldType.monetary => (l.labelsCustomFieldMonetary, Icons.payments_outlined),
    CustomFieldType.documentlink => (l.labelsCustomFieldDocumentLink, Icons.file_copy_outlined),
    CustomFieldType.select => (l.labelsCustomFieldSelect, Icons.list_alt),
    CustomFieldType.longtext => (l.labelsCustomFieldLongText, Icons.notes),
  };
}
