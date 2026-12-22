import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/data/repository.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/payment/girocode_qr.dart';
import 'package:paperdeck/features/payment/payment_screen.dart';
import 'package:paperdeck/features/payment/payment_settings.dart';
import 'package:paperdeck/features/payment/payment_settings_screen.dart';
import 'package:paperdeck/features/payment/payment_write_back.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _content = '''
Stadtwerke Beispiel GmbH
Rechnungsnummer: RE-2024-0042
Gesamtbetrag 1.234,56 €
IBAN: AT61 1904 3002 3457 3201
BIC: GIBAATWWXXX
''';
const _ibanField = CustomField(id: 1, name: 'IBAN', dataType: CustomFieldType.string);
const _amountField = CustomField(id: 2, name: 'Betrag', dataType: CustomFieldType.monetary);

final _account = ServerAccount(id: 'acc', baseUrl: 'https://paperless.example.com', username: 'u');

Future<List<Override>> _overrides({Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  return [
    sharedPreferencesProvider.overrideWithValue(p),
    activeAccountProvider.overrideWithValue(_account),
    lookupProvider.overrideWith(
      (_) async => Lookup(
        correspondents: {5: const Label(kind: LabelKind.correspondent, id: 5, name: 'Stadtwerke Beispiel')},
        customFields: {1: _ibanField, 2: _amountField},
      ),
    ),
    customFieldsProvider.overrideWith((_) async => Cached([_ibanField, _amountField])),
  ];
}

Future<void> _pump(WidgetTester tester, Widget home, List<Override> overrides, {String locale = 'en'}) async {
  tester.view.physicalSize = const Size(800, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.dark(),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _qr = find.byType(GiroCodeQr);

void main() {
  const doc = Document(id: 7, title: 'Rechnung Strom', content: _content, correspondent: 5);

  testWidgets('review screen shows detected values with source hints and a QR code', (tester) async {
    await _pump(tester, const PaymentScreen(document: doc), await _overrides());
    expect(find.widgetWithText(TextFormField, 'Stadtwerke Beispiel'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'AT61 1904 3002 3457 3201'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'GIBAATWWXXX'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '1234.56'), findsOneWidget);
    expect(find.text('from correspondent'), findsOneWidget);
    expect(find.text('from OCR text'), findsNWidgets(4)); // IBAN, BIC, amount, remittance (= reference)
    expect(_qr, findsOneWidget);
    expect(tester.getSize(_qr).width, greaterThanOrEqualTo(200));
    expect(find.text('Copy all'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
  });

  testWidgets('an invalid IBAN shows an error and hides the QR code; fixing it brings it back', (tester) async {
    await _pump(tester, const PaymentScreen(document: doc), await _overrides());
    final iban = find.widgetWithText(TextFormField, 'AT61 1904 3002 3457 3201');
    await tester.enterText(iban, 'AT62 1904 3002 3457 3201');
    await tester.pumpAndSettle();
    expect(find.text('Not a valid IBAN (check digits do not match)'), findsOneWidget);
    expect(_qr, findsNothing);
    expect(find.text('Complete the form to show the QR code.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'AT62 1904 3002 3457 3201'), 'at611904300234573201');
    await tester.pumpAndSettle();
    expect(find.text('AT61 1904 3002 3457 3201'), findsOneWidget); // grouped and upper cased while typing
    expect(_qr, findsOneWidget);
    expect(find.text('manual'), findsNothing); // same value as detected → still labelled with its source
    await tester.enterText(find.widgetWithText(TextFormField, 'Stadtwerke Beispiel'), 'Other GmbH');
    await tester.pumpAndSettle();
    expect(find.text('manual'), findsOneWidget);
  });

  testWidgets('invalid amount hides the QR code, empty name too', (tester) async {
    await _pump(tester, const PaymentScreen(document: doc), await _overrides());
    await tester.enterText(find.widgetWithText(TextFormField, '1234.56'), '-5');
    await tester.pumpAndSettle();
    expect(find.text('Enter an amount between 0.01 and 999,999,999.99'), findsOneWidget);
    expect(_qr, findsNothing);
    await tester.enterText(find.widgetWithText(TextFormField, '-5'), '5,5');
    await tester.enterText(find.widgetWithText(TextFormField, 'Stadtwerke Beispiel'), '');
    await tester.pumpAndSettle();
    expect(find.text('Required'), findsOneWidget);
    expect(_qr, findsNothing);
  });

  testWidgets('German UI; mapped custom fields are labelled as source', (tester) async {
    const mapped = Document(
      id: 7,
      title: 'Rechnung',
      content: '',
      customFields: [CustomFieldValue(field: 1, value: 'DE89 3704 0044 0532 0130 00')],
    );
    await _pump(
      tester,
      const PaymentScreen(document: mapped),
      await _overrides(prefs: {'payment.acc.ibanField': 1}),
      locale: 'de',
    );
    expect(find.text('Mit GiroCode überweisen'), findsOneWidget);
    expect(find.text('aus Feld IBAN'), findsOneWidget);
    expect(find.text('Empfänger'), findsOneWidget);
    expect(_qr, findsNothing); // recipient name is missing
  });

  testWidgets('payment settings persist per account and own IBANs are validated', (tester) async {
    final overrides = await _overrides();
    await _pump(tester, const PaymentSettingsScreen(), overrides);
    await tester.tap(find.text('IBAN field'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('IBAN').last);
    await tester.pumpAndSettle();
    // add own IBAN: invalid first, then valid
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'AT00 0000');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Not a valid IBAN (check digits do not match)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'at02 2050 3021 0102 3600');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('AT02 2050 3021 0102 3600'), findsOneWidget);

    final prefs = overrides.isEmpty ? null : await SharedPreferences.getInstance();
    final reloaded = PaymentSettings.load(prefs!, 'acc');
    expect(reloaded.ibanField, 1);
    expect(reloaded.ownIbans, ['AT022050302101023600']);
    expect(PaymentSettings.load(prefs, 'other').ibanField, isNull);
  });

  test('settings round trip removes cleared fields', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await const PaymentSettings(ibanField: 1, amountField: 2, referenceField: 3, ownIbans: ['A']).save(prefs, 'a');
    final loaded = PaymentSettings.load(prefs, 'a');
    expect([loaded.ibanField, loaded.amountField, loaded.referenceField], [1, 2, 3]);
    await loaded.copyWith(amountField: null).save(prefs, 'a');
    expect(PaymentSettings.load(prefs, 'a').amountField, isNull);
    expect(PaymentSettings.load(prefs, 'a').ibanField, 1);
  });

  testWidgets('QR modules are produced and the share image is a PNG', (tester) async {
    const payload = 'BCD\n002\n1\nSCT\n\nA\nDE89370400440532013000';
    final modules = qrModules(payload);
    expect(modules.length, greaterThan(100));
    expect(modules.every((r) => r.left >= 0 && r.right <= 1.0001 && r.bottom <= 1.0001), isTrue);
    final png = await tester.runAsync(() => renderQrPng(payload, side: 256));
    expect(png!.sublist(1, 4), 'PNG'.codeUnits);
  });

  group('write back', () {
    const settings = PaymentSettings(ibanField: 1, amountField: 2);
    final fields = {1: _ibanField, 2: _amountField};

    test('updates mapped fields and keeps the others', () {
      const doc = Document(
        id: 1,
        title: 't',
        customFields: [
          CustomFieldValue(field: 9, value: 'x'),
          CustomFieldValue(field: 1, value: 'old'),
        ],
      );
      final result = customFieldsWithPayment(
        doc: doc,
        fields: fields,
        settings: settings,
        iban: 'AT611904300234573201',
        amountCents: 123456,
      );
      expect(result, [
        {'field': 9, 'value': 'x'},
        {'field': 1, 'value': 'AT61 1904 3002 3457 3201'},
        {'field': 2, 'value': 'EUR1234.56'},
      ]);
    });

    test('nothing to do when the values are already stored', () {
      const doc = Document(
        id: 1,
        title: 't',
        customFields: [
          CustomFieldValue(field: 1, value: 'AT61 1904 3002 3457 3201'),
          CustomFieldValue(field: 2, value: 'EUR1.00'),
        ],
      );
      expect(
        customFieldsWithPayment(
          doc: doc,
          fields: fields,
          settings: settings,
          iban: 'AT611904300234573201',
          amountCents: 100,
        ),
        isNull,
      );
    });
  });
}
