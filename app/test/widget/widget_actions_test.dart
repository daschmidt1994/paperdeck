import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/app/router.dart';
import 'package:paperdeck/features/upload/add_document_sheet.dart';
import 'package:paperdeck/features/widget/widget_actions.dart';
import 'package:paperdeck/features/widget/widget_launch.dart';

void main() {
  WidgetAction? parse(String uri) => parseWidgetUri(Uri.parse(uri));

  test('parses the widget actions', () {
    expect(parse('paperdeck-widget://scan'), isA<WidgetScan>());
    expect(parse('paperdeck-widget://upload'), isA<WidgetUpload>());
    expect(parse('paperdeck-widget://inbox'), isA<WidgetOpenInbox>());
    expect(parse('paperdeck-widget://search'), isA<WidgetSearch>());
    expect(widgetTarget(const WidgetSearch()), const WidgetTarget(location: Routes.search));
    expect(parse('paperdeck-widget://open'), isA<WidgetOpenApp>());
    expect(parse('PaperDeck-Widget://scan'), isA<WidgetScan>());
  });

  test('parses a document with an optional account', () {
    final plain = parse('paperdeck-widget://document/42')! as WidgetOpenDocument;
    expect(plain.id, 42);
    expect(plain.accountId, isNull);
    final account = parse('paperdeck-widget://document/7?account=abc')! as WidgetOpenDocument;
    expect(account.accountId, 'abc');
  });

  test('rejects other schemes, unknown hosts and bad ids', () {
    expect(parse('https://paperless.example.com/documents/1'), isNull);
    expect(parse('paperdeck-widget://evil'), isNull);
    expect(parse('paperdeck-widget://document'), isNull);
    expect(parse('paperdeck-widget://document/abc'), isNull);
    expect(parse('paperdeck-widget://document/-3'), isNull);
    expect(parse('paperdeck-widget://document/1/2'), isNull);
  });

  test('maps actions to targets', () {
    expect(widgetTarget(const WidgetOpenApp()), isNull);
    expect(widgetTarget(const WidgetScan()), const WidgetTarget(addSource: AddSource.scanner));
    expect(widgetTarget(const WidgetUpload()), const WidgetTarget(addSource: AddSource.picker));
    expect(widgetTarget(const WidgetOpenInbox()), const WidgetTarget(location: Routes.inbox));
    expect(widgetTarget(const WidgetOpenDocument(5)), const WidgetTarget(location: '/documents/5'));
    expect(
      widgetTarget(const WidgetOpenDocument(5, accountId: 'a b')),
      const WidgetTarget(location: '/documents/5?account=a+b'),
    );
  });
}
