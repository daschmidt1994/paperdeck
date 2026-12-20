import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/push/push_rules.dart';

void main() {
  test('editable condition trees round-trip', () {
    const filters = RuleFilters(tags: {7, 2}, correspondents: {3});
    final tree = filters.toTree()!;
    expect(tree['children'], [
      {
        'kind': 'tags',
        'mode': 'any',
        'ids': [2, 7],
      },
      {
        'kind': 'correspondent',
        'ids': [3],
      },
    ]);
    final back = RuleFilters.parse(tree)!;
    expect(back.tags, {2, 7});
    expect(back.correspondents, {3});
    expect(const RuleFilters().toTree(), isNull);
    expect(RuleFilters.parse(null)!.isEmpty, isTrue);
  });

  test('advanced trees are not editable and stay untouched', () {
    for (final tree in [
      {'kind': 'group', 'op': 'or', 'children': []},
      {
        'kind': 'group',
        'children': [
          {
            'kind': 'tags',
            'mode': 'none',
            'ids': [1],
          },
        ],
      },
      {
        'kind': 'group',
        'children': [
          {'kind': 'custom_field', 'field_id': 1},
        ],
      },
      {
        'kind': 'tags',
        'ids': [1],
      },
    ]) {
      expect(RuleFilters.parse(tree), isNull, reason: '$tree');
    }
  });
}
