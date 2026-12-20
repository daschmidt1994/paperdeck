import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/labels/labels_providers.dart';
import 'package:paperdeck/core/api/models.dart';

void main() {
  group('LabelFormData validation', () {
    test('valid tag form', () {
      final form = LabelFormData(
        kind: LabelKind.tag,
        name: 'Test',
        color: '#a6cee3',
      );
      final errors = form.validate();
      expect(errors, isEmpty);
    });

    test('invalid: empty name', () {
      final form = LabelFormData(kind: LabelKind.tag, name: '');
      final errors = form.validate();
      expect(errors['name'], isNotNull);
    });

    test('invalid: empty color for tag', () {
      final form = LabelFormData(kind: LabelKind.tag, name: 'Test', color: '');
      final errors = form.validate();
      expect(errors['color'], isNotNull);
    });

    test('invalid: invalid hex color', () {
      final form = LabelFormData(kind: LabelKind.tag, name: 'Test', color: 'xyz');
      final errors = form.validate();
      expect(errors['color'], isNotNull);
    });

    test('valid: correct hex color', () {
      final form = LabelFormData(kind: LabelKind.tag, name: 'Test', color: '#ff0000');
      final errors = form.validate();
      expect(errors['color'], isNull);
    });

    test('invalid: storage path without path', () {
      final form = LabelFormData(kind: LabelKind.storagePath, name: 'Test', path: '');
      final errors = form.validate();
      expect(errors['path'], isNotNull);
    });

    test('valid: storage path with path', () {
      final form = LabelFormData(kind: LabelKind.storagePath, name: 'Test', path: '{year}');
      final errors = form.validate();
      expect(errors, isEmpty);
    });

    test('invalid: match required for non-auto/non-none algorithm', () {
      final form = LabelFormData(
        kind: LabelKind.tag,
        name: 'Test',
        color: '#a6cee3',
        matchingAlgorithm: MatchingAlgorithm.any,
        match: '',
      );
      final errors = form.validate();
      expect(errors['match'], isNotNull);
    });

    test('valid: auto algorithm without match', () {
      final form = LabelFormData(
        kind: LabelKind.tag,
        name: 'Test',
        color: '#a6cee3',
        matchingAlgorithm: MatchingAlgorithm.auto,
        match: '',
      );
      final errors = form.validate();
      expect(errors['match'], isNull);
    });

    test('valid: none algorithm without match', () {
      final form = LabelFormData(
        kind: LabelKind.tag,
        name: 'Test',
        color: '#a6cee3',
        matchingAlgorithm: MatchingAlgorithm.none,
        match: '',
      );
      final errors = form.validate();
      expect(errors['match'], isNull);
    });

    test('toLabel returns null when invalid', () {
      final form = LabelFormData(kind: LabelKind.tag, name: '');
      expect(form.toLabel(LabelKind.tag), isNull);
    });

    test('toLabel returns label when valid', () {
      final form = LabelFormData(
        kind: LabelKind.tag,
        name: 'Test',
        color: '#a6cee3',
      );
      final label = form.toLabel(LabelKind.tag);
      expect(label, isNotNull);
      expect(label!.name, 'Test');
      expect(label.color, '#a6cee3');
    });
  });

  group('parseColorHex', () {
    test('valid hex', () {
      expect(parseColorHex('#ff0000'), '#ff0000');
      expect(parseColorHex('ff0000'), '#ff0000');
    });

    test('invalid: too short', () {
      expect(parseColorHex('#f00'), isNull);
    });

    test('invalid: non-hex', () {
      expect(parseColorHex('#gggggg'), isNull);
    });

    test('null/empty', () {
      expect(parseColorHex(null), isNull);
      expect(parseColorHex(''), isNull);
    });
  });

  group('sortLabels', () {
    test('sort by name ascending', () {
      final labels = [
        Label(kind: LabelKind.tag, id: 1, name: 'Zebra', documentCount: 10),
        Label(kind: LabelKind.tag, id: 2, name: 'Apple', documentCount: 20),
      ];
      final sorted = sortLabels(labels, LabelSort.nameAsc);
      expect(sorted[0].name, 'Apple');
      expect(sorted[1].name, 'Zebra');
    });

    test('sort by document count descending', () {
      final labels = [
        Label(kind: LabelKind.tag, id: 1, name: 'A', documentCount: 10),
        Label(kind: LabelKind.tag, id: 2, name: 'B', documentCount: 20),
      ];
      final sorted = sortLabels(labels, LabelSort.documentCountDesc);
      expect(sorted[0].name, 'B');
      expect(sorted[1].name, 'A');
    });
  });
}
