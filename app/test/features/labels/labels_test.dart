import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/features/labels/custom_field_form.dart';
import 'package:paperdeck/features/labels/labels_providers.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

void main() {
  final l = lookupAppLocalizations(const Locale('en'));
  const tag = Label(kind: LabelKind.tag, name: 'Work', id: 8, color: '#ffffff');

  test('normalizes colors with or without a leading hash', () {
    expect(parseColorHex(' #AaBBCC '), '#aabbcc');
    expect(parseColorHex('ff0000'), '#ff0000');
    expect(parseColorHex('#000000'), '#000000');
  });

  test('rejects invalid tag colors including a sign or misplaced hash', () {
    for (final value in ['', ' ', '#fff', 'gggggg', '#12345678', '12#3456', '-12345', '+00000']) {
      expect(parseColorHex(value), isNull);
      expect(validateLabel(l, tag.copyWith(color: value)), contains('color'));
    }
    expect(parseColorHex(null), isNull);
  });

  test('label and field names follow the API limits', () {
    expect(validateLabel(l, tag.copyWith(name: '   ')), contains('name'));
    expect(validateName(l, 'a' * 128), isNull);
    expect(validateName(l, 'a' * 129), isNotNull);
    expect(validateName(l, '😀' * 128), isNull);
  });

  test('only explicit matching rules require text, up to 256 characters', () {
    for (final algorithm in MatchingAlgorithm.values) {
      final label = tag.copyWith(matchingAlgorithm: algorithm);
      expect(
        validateLabel(l, label).containsKey('match'),
        algorithm != MatchingAlgorithm.none && algorithm != MatchingAlgorithm.auto,
      );
      expect(validateLabel(l, label.copyWith(match: 'a' * 256)), isEmpty);
    }
    expect(
      validateLabel(l, tag.copyWith(matchingAlgorithm: MatchingAlgorithm.any, match: 'a' * 257)),
      contains('match'),
    );
  });

  test('storage template required without an invented length limit', () {
    const path = Label(kind: LabelKind.storagePath, name: 'Bills', id: 0);
    expect(validateLabel(l, path), contains('path'));
    expect(validateLabel(l, path.copyWith(path: 'a' * 257)), isEmpty);
  });

  test('cannot select the edited tag or any descendant as its parent', () {
    final candidates = parentCandidates([
      tag,
      const Label(kind: LabelKind.tag, name: 'Child', id: 3, parent: 8),
      const Label(kind: LabelKind.tag, name: 'Grandchild', id: 4, parent: 3),
      const Label(kind: LabelKind.tag, name: 'Other', id: 5),
    ], 8);
    expect(candidates.single.id, 5);
  });

  test('existing select IDs survive renames and new options let Paperless choose the ID', () {
    final draft = OptionDraft(id: 'stable', label: 'Before')..label = ' After ';
    expect(draft.toJson(), {'id': 'stable', 'label': 'After'});
    expect(OptionDraft(label: 'New').toJson(), {'label': 'New'});
  });
}
