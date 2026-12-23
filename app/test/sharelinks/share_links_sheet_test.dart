import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperdeck/core/accounts/session.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/api/paperless_client.dart';
import 'package:paperdeck/features/sharelinks/share_links_sheet.dart';
import 'package:paperdeck/l10n/gen/app_localizations.dart';

import '../helpers/fake_adapter.dart';

void main() {
  const link = {
    'id': 42,
    'slug': 'old',
    'created': '2026-01-03T08:20:00Z',
    'expiration': null,
    'file_version': 'original',
  };
  late FakeAdapter adapter;
  String? copied;

  Future<void> open(WidgetTester tester, {bool archive = true, FakeResponse? response}) async {
    adapter = FakeAdapter();
    final client = PaperlessClient(baseUrl: 'https://example.com/prefix/', token: '', dio: fakeDio(adapter));
    adapter.on('GET', '/api/documents/7/share_links/', (_) => response ?? FakeResponse(200, json: [link]));
    adapter.on(
      'POST',
      '/api/share_links/',
      (req) =>
          FakeResponse(201, json: {...link, ...jsonDecode(req.body!) as Map<String, dynamic>, 'id': 43, 'slug': 'new'}),
    );
    adapter.on('DELETE', '/api/share_links/42/', (_) => FakeResponse(204));
    copied = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [clientProvider.overrideWithValue(client)],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showShareLinks(
                  context,
                  Document(
                    id: 7,
                    title: 'Document',
                    userCanChange: false,
                    archivedFileName: archive ? 'doc.pdf' : null,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('lists links, copies URLs and creates a seven-day archive link first', (tester) async {
    await open(tester);
    expect(find.text('Anyone with the link can open the document without signing in.'), findsOneWidget);
    expect(find.text('Never expires'), findsOneWidget);
    expect(find.text('Original'), findsOneWidget);
    await tap(tester, find.byTooltip('Copy link'));
    expect(copied, 'https://example.com/prefix/share/old');
    await tap(tester, find.text('Create link'));
    final before = DateTime.now().toUtc().add(const Duration(days: 7));
    await tap(tester, find.text('Create'));
    final body = jsonDecode(adapter.requests.last.body!);
    expect(body['document'], 7);
    expect(body['file_version'], 'archive');
    final expiry = DateTime.parse(body['expiration']);
    expect(expiry.isUtc, isTrue);
    expect(expiry.isBefore(before), isFalse);
    expect(expiry.isAfter(DateTime.now().toUtc().add(const Duration(days: 7))), isFalse);
    expect(copied, 'https://example.com/prefix/share/new');
    expect(find.text('Link copied'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Archived PDF')).dy, lessThan(tester.getTopLeft(find.text('Original')).dy));
  });

  testWidgets('without an archive only the original can be shared, including indefinitely', (tester) async {
    await open(tester, archive: false, response: FakeResponse(200, json: []));
    expect(find.text('No share links'), findsOneWidget);
    await tap(tester, find.text('Create link'));
    expect(find.text('Archived PDF'), findsNothing);
    await tap(tester, find.text('Never'));
    await tap(tester, find.text('Create'));
    expect(jsonDecode(adapter.requests.last.body!), {'document': 7, 'expiration': null, 'file_version': 'original'});
    expect(find.text('Never expires'), findsOneWidget);
    expect(copied, 'https://example.com/prefix/share/new');
  });

  testWidgets('marks expired links and only revokes after confirmation', (tester) async {
    await open(
      tester,
      response: FakeResponse(
        200,
        json: [
          {...link, 'expiration': '2020-01-01T00:00:00Z'},
        ],
      ),
    );
    expect(find.text('Expired'), findsOneWidget);
    await tap(tester, find.byTooltip('Delete'));
    await tap(tester, find.text('Cancel'));
    expect(adapter.requests, hasLength(1));
    await tap(tester, find.byTooltip('Delete'));
    await tap(tester, find.text('Delete'));
    expect(adapter.requests.last.method, 'DELETE');
    expect(adapter.requests.last.path, '/api/share_links/42/');
    expect(find.text('No share links'), findsOneWidget);
  });

  testWidgets('surfaces server permission errors and retries without storing links', (tester) async {
    await open(tester, response: FakeResponse(403, json: {'detail': 'Cannot list links'}));
    expect(find.text('Cannot list links'), findsOneWidget);
    adapter.on('GET', '/api/documents/7/share_links/', (_) => FakeResponse(200, json: []));
    await tap(tester, find.text('Retry'));
    adapter.on('POST', '/api/share_links/', (_) => FakeResponse(403, bytes: 'Cannot create links'.codeUnits));
    await tap(tester, find.text('Create link'));
    await tap(tester, find.text('Create'));
    expect(find.text('Cannot create links'), findsOneWidget);
    expect(copied, isNull);
    expect(find.text('No share links'), findsOneWidget);
  });

  testWidgets('shares the public URL as text with an iPad anchor', (tester) async {
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    MethodCall? sent;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      sent = call;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await open(tester);
    await tap(tester, find.byTooltip('Share'));
    expect(sent?.method, 'share');
    expect(sent?.arguments['text'], 'https://example.com/prefix/share/old');
    expect(sent?.arguments['originWidth'], greaterThan(0));
    expect(sent?.arguments['originHeight'], greaterThan(0));
  });
}
