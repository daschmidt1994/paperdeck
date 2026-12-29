import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/distribution.dart';
import 'package:paperdeck/features/donate/donate.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

void main() {
  Future<void> pump(WidgetTester tester, Distribution distribution) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [distributionProvider.overrideWithValue(distribution)],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Consumer(builder: (context, ref, _) => Column(children: donateSettingsRows(context, ref))),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('GitHub build on Android links to PayPal', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await pump(tester, Distribution.github);
      expect(find.text('Support Paperdeck'), findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(find.byType(Scaffold)));
      expect(container.read(donationUriProvider), Uri.parse('https://www.paypal.me/daschmidt94'));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Play build never shows a donation link (Play payments policy)', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await pump(tester, Distribution.play);
      expect(find.text('Support Paperdeck'), findsNothing);
      expect(find.byType(ListTile), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Dev build shows no donation link', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await pump(tester, Distribution.dev);
      expect(find.text('Support Paperdeck'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('iOS never shows a donation link (App Store rules)', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await pump(tester, Distribution.github);
      expect(find.text('Support Paperdeck'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
