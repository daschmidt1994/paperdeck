import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/data/repository.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/receipts/receipt_defaults.dart';
import 'package:paperdeck/features/receipts/receipt_download.dart';
import 'package:paperdeck/features/receipts/receipt_flow.dart';
import 'package:paperdeck/features/upload/add_document_sheet.dart';
import 'package:paperdeck/features/upload/upload_queue.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

class _Defaults extends ReceiptDefaultsNotifier {
  @override
  ReceiptDefaults build() => const ReceiptDefaults(tags: {3, 99}, correspondent: 3);
}

Widget _app(Widget home, {String locale = 'en', List<Override> overrides = const []}) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(
    locale: Locale(locale),
    theme: AppTheme.light(),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  ),
);

void main() {
  testWidgets('add sheet shows the receipt row in English and German', (tester) async {
    for (final (locale, title) in [('en', 'Receipt (QR code)'), ('de', 'Kassenbon (QR-Code)')]) {
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: IconButton(onPressed: () => showAddDocumentSheet(context), icon: const Icon(Icons.add)),
            ),
          ),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.byIcon(Icons.receipt_long), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('review applies defaults, drops deleted labels and returns the metadata', (tester) async {
    UploadMetadata? result;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.push<UploadMetadata>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ReceiptReviewScreen(
                      receipt: PreparedReceipt(
                        bytes: Uint8List.fromList('%PDF-1.7'.codeUnits),
                        fileName: 'kassenbon.pdf',
                        type: ReceiptFileType.pdf,
                        title: 'Kassenbon 15.03.2024 12,34 €',
                        created: DateTime(2024, 3, 15),
                      ),
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
        overrides: [
          receiptDefaultsProvider.overrideWith(_Defaults.new),
          for (final kind in LabelKind.values)
            labelsProvider(kind)
                .overrideWith((_) async => Cached([Label(kind: kind, id: 3, name: 'Label ${kind.name}')])),
        ],
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Kassenbon 15.03.2024 12,34 €'), findsOneWidget);
    expect(find.text('Label tag'), findsOneWidget);
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();
    expect(result!.title, 'Kassenbon 15.03.2024 12,34 €');
    expect(result!.created, DateTime(2024, 3, 15));
    expect(result!.tags, [3]);
    expect(result!.correspondent, 3);
    expect(result!.documentType, isNull);
  });
}
