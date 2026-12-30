import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/core/widgets/common.dart';

Future<Color> chipColor(WidgetTester tester, String? color, String? textColor, ThemeData theme) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Scaffold(
        body: TagChip(name: 'Steuer', color: color, textColor: textColor),
      ),
    ),
  );
  final text = tester.widget<Text>(find.text('Steuer'));
  return text.style!.color!;
}

void main() {
  test('contrastRatio matches the WCAG definition at both ends', () {
    expect(contrastRatio(Colors.black, Colors.white), closeTo(21, 0.01));
    expect(contrastRatio(Colors.white, Colors.white), closeTo(1, 0.01));
    expect(contrastRatio(Colors.black, Colors.black), closeTo(1, 0.5));
  });

  test('readableOn keeps a provided colour only when it is readable', () {
    final yellow = parseHexColor('#ffff00', Colors.grey);
    // White on yellow is unreadable (ratio ~1.07); the chip must fall back to black.
    expect(readableOn(yellow, Colors.white), Colors.black);
    expect(contrastRatio(yellow, readableOn(yellow, Colors.white)), greaterThanOrEqualTo(minTextContrast));
    // A good server pair is kept as is.
    final navy = parseHexColor('#000080', Colors.grey);
    expect(readableOn(yellow, navy), navy);
    // Without a server text colour the more contrasting of black and white wins.
    expect(readableOn(Colors.black), Colors.white);
    expect(readableOn(Colors.white), Colors.black);
    expect(parseHexColorOrNull('not-a-colour'), isNull);
  });

  testWidgets('a tag chip with unreadable server colours still has AA contrast, light and dark', (tester) async {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      // Paperless allows any pairing. A tag can carry white text on yellow (1.07:1): it has to fall back to black.
      final yellow = parseHexColor('#ffff00', Colors.grey);
      var fg = await chipColor(tester, '#ffff00', '#ffffff', theme);
      expect(contrastRatio(yellow, fg), greaterThanOrEqualTo(minTextContrast), reason: '${theme.brightness}');
      expect(fg, Colors.black);
      // Without a server text colour mid grey gets white (4.88:1), not black (4.30:1).
      final grey = parseHexColor('#717171', Colors.grey);
      fg = await chipColor(tester, '#717171', null, theme);
      expect(contrastRatio(grey, fg), greaterThanOrEqualTo(minTextContrast), reason: '${theme.brightness}');
      expect(fg, Colors.white);
    }
  });

  testWidgets('a tag chip keeps a readable server text colour', (tester) async {
    final fg = await chipColor(tester, '#ffff00', '#000080', AppTheme.light());
    expect(fg, parseHexColor('#000080', Colors.grey));
  });
}
