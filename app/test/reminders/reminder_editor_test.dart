import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/server_account.dart';
import 'package:paperdeck/core/data/repository.dart';
import 'package:paperdeck/core/theme/app_theme.dart';
import 'package:paperdeck/features/notifications/notifications_providers.dart';
import 'package:paperdeck/features/push/push_server_client.dart';
import 'package:paperdeck/features/push/push_server_store.dart';
import 'package:paperdeck/features/reminders/reminder_editor.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

const _paired = PushServerConnection(
  url: 'https://push.example.com',
  apiToken: 'secret',
  instanceId: 'inst',
  deviceId: 'dev',
  transport: 'fcm',
);

Future<FakeAdapter> _pump(
  WidgetTester tester, {
  required FakeAdapter adapter,
  Map<int, CustomField> fields = const {},
}) async {
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        activeAccountProvider.overrideWithValue(
          const ServerAccount(
            id: 'local',
            baseUrl: 'https://p.example.com',
            username: 'u',
          ),
        ),
        pushConnectionProvider.overrideWith((_) async => _paired),
        lookupProvider.overrideWith((_) async => Lookup(customFields: fields)),
        pushClientFactoryProvider.overrideWithValue(
          (c) => PushServerClient(
            baseUrl: c.url,
            token: c.apiToken,
            dio: fakeDio(adapter, baseUrl: c.url),
          ),
        ),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.dark(),
        home: const ReminderEditor(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return adapter;
}

void main() {
  testWidgets(
    'date presets need a date field; none available explains why and blocks saving',
    (tester) async {
      await _pump(tester, adapter: FakeAdapter());
      expect(find.textContaining('no date custom fields'), findsOneWidget);
      final save = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(save.onPressed, isNull);
    },
  );

  testWidgets('invoice due with a date field posts the preset payload', (
    tester,
  ) async {
    final adapter = FakeAdapter()
      ..on(
        'POST',
        '/api/v1/reminders',
        (_) => FakeResponse(201, json: {'id': '1'}),
      );
    await _pump(
      tester,
      adapter: adapter,
      fields: {
        5: const CustomField(
          id: 5,
          name: 'Due date',
          dataType: CustomFieldType.date,
        ),
      },
    );
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Due date').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final body = jsonDecode(adapter.requests.single.body!) as Map;
    expect(body['name'], 'Invoice due');
    expect(body['kind'], 'custom_field_date');
    final config = body['config'] as Map;
    expect(
      {
        for (final k in [
          'field_id',
          'offset_days',
          'direction',
          'event_type',
          'time',
        ])
          k: config[k],
      },
      {
        'field_id': 5,
        'offset_days': 3,
        'direction': 'before',
        'event_type': 'invoice_due',
        'time': '08:00',
      },
    );
  });

  testWidgets('a 422 detail is shown inline and the editor stays open', (
    tester,
  ) async {
    final adapter = FakeAdapter()
      ..on(
        'POST',
        '/api/v1/reminders',
        (_) => FakeResponse(
          422,
          json: {'detail': 'invalid reminder: unknown time zone: Nowhere/Land'},
        ),
      );
    await _pump(tester, adapter: adapter);
    await tester.tap(find.text('Custom reminder'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('invalid reminder: unknown time zone: Nowhere/Land'),
      findsOneWidget,
    );
    expect(find.byType(ReminderEditor), findsOneWidget);
    final body = jsonDecode(adapter.requests.single.body!) as Map;
    expect(body['kind'], 'custom');
    expect((body['config'] as Map)['at'], isA<String>());
  });

  testWidgets('an unknown time zone blocks saving', (tester) async {
    await _pump(tester, adapter: FakeAdapter());
    await tester.tap(find.text('Custom reminder'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextField).last);
    await tester.enterText(
      find.widgetWithText(TextField, 'Time zone'),
      'Mars/Olympus',
    );
    await tester.pumpAndSettle();
    expect(find.text('Unknown time zone'), findsOneWidget);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNull,
    );
  });
}
