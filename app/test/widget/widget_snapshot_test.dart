import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/features/widget/widget_snapshot.dart';

WidgetSnapshot build({bool showTitles = true, List<WidgetDocument>? titles, int inbox = 4, int total = 120}) =>
    WidgetSnapshot.signedIn(
      accountId: 'a1',
      accountLabel: 'Home',
      inbox: inbox,
      total: total,
      updatedAt: DateTime.utc(2026, 1, 2, 3, 4),
      showTitles: showTitles,
      titles: titles ?? [for (var i = 1; i <= 5; i++) WidgetDocument(i, 'Doc $i')],
    );

void main() {
  test('carries counts, account and timestamp', () {
    final prefs = build().toPrefs();
    expect(prefs[WidgetKeys.state], 'signed_in');
    expect(prefs[WidgetKeys.inbox], 4);
    expect(prefs[WidgetKeys.total], 120);
    expect(prefs[WidgetKeys.account], 'Home');
    expect(prefs[WidgetKeys.updatedAt], DateTime.utc(2026, 1, 2, 3, 4).millisecondsSinceEpoch);
    expect(prefs[WidgetKeys.newAt], 0);
  });

  test('keeps at most three titles', () {
    final docs = jsonDecode(build().toPrefs()[WidgetKeys.documents]! as String) as List;
    expect(docs.map((d) => (d as Map)['id']), [1, 2, 3]);
  });

  test('titles are dropped when the privacy setting is off', () {
    final prefs = build(showTitles: false).toPrefs();
    expect(prefs[WidgetKeys.showTitles], false);
    expect(prefs[WidgetKeys.documents], '[]');
    expect(jsonEncode(prefs), isNot(contains('Doc 1')));
  });

  test('negative counts are clamped and long titles shortened', () {
    final s = build(inbox: -1, total: -5, titles: [WidgetDocument(1, 'x' * 500)]);
    expect(s.inbox, 0);
    expect(s.total, 0);
    expect(s.documents.single.title.length, 120);
  });

  test('signed-out snapshot has no account data or titles', () {
    final prefs = const WidgetSnapshot.signedOut().toPrefs();
    expect(prefs[WidgetKeys.state], 'signed_out');
    expect(prefs[WidgetKeys.account], '');
    expect(prefs[WidgetKeys.accountId], '');
    expect(prefs[WidgetKeys.documents], '[]');
    expect(prefs[WidgetKeys.inbox], 0);
  });

  test('equality ignores nothing visible', () {
    expect(build(), build());
    expect(build(), isNot(build(inbox: 5)));
    expect(build(), isNot(build(titles: [WidgetDocument(9, 'Other')])));
  });
}
