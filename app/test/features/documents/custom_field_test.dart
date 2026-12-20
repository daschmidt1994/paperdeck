/// Unit tests for custom field value formatting / parsing.

import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/features/documents/custom_field_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Custom field formatting', () {
    test('monetary field formats correctly', () {
      final cf = CustomField(
        id: 1,
        name: 'Amount',
        dataType: CustomFieldType.monetary,
        extraData: {'default_currency': 'EUR'},
      );
      expect(formatCustomFieldValue(cf, 'EUR29.99'), contains('EUR'));
      expect(formatCustomFieldValue(cf, '100.50'), contains('EUR'));
    });

    test('date field formats as dd.MM.yyyy', () {
      final cf = CustomField(id: 2, name: 'Issue Date', dataType: CustomFieldType.date);
      final formatted = formatCustomFieldValue(cf, DateTime(2023, 7, 15));
      expect(formatted, '15.7.2023');
    });

    test('boolean formats Yes/No', () {
      final cf = CustomField(id: 3, name: 'Active', dataType: CustomFieldType.boolean);
      expect(formatCustomFieldValue(cf, true), isNot('true')); // "Yes" or similar
      expect(formatCustomFieldValue(cf, false), isNot('false'));
    });

    test('integer field formats correctly', () {
      final cf = CustomField(id: 4, name: 'Count', dataType: CustomFieldType.integer);
      expect(formatCustomFieldValue(cf, 42), '42');
      expect(formatCustomFieldValue(cf, null), isEmpty);
    });

    test('float field formats correctly', () {
      final cf = CustomField(id: 5, name: 'Ratio', dataType: CustomFieldType.float);
      expect(formatCustomFieldValue(cf, 3.14), '3.14');
    });

    test('select field shows label when options available', () {
      final cf = CustomField(
        id: 6,
        name: 'Priority',
        dataType: CustomFieldType.select,
        extraData: {'select_options': [
          {'id': 'low', 'label': 'Low'},
          {'id': 'high', 'label': 'High'},
        ]},
      );
      expect(formatCustomFieldValue(cf, 'high'), 'High');
      expect(formatCustomFieldValue(cf, 'low'), 'Low');
    });

    test('documentlink formats as Document #id', () {
      final cf = CustomField(id: 7, name: 'Related', dataType: CustomFieldType.documentlink);
      expect(formatCustomFieldValue(cf, 123), contains('123'));
    });

    test('longtext returns raw value', () {
      final cf = CustomField(id: 8, name: 'Notes', dataType: CustomFieldType.longtext);
      expect(formatCustomFieldValue(cf, 'Some notes here'), 'Some notes here');
    });

    test('null value returns empty string', () {
      final cf = CustomField(id: 9, name: 'Test', dataType: CustomFieldType.string);
      expect(formatCustomFieldValue(cf, null), isEmpty);
    });

    test('empty string returns empty', () {
      final cf = CustomField(id: 10, name: 'Test', dataType: CustomFieldType.string);
      expect(formatCustomFieldValue(cf, ''), isEmpty);
    });
  });

  group('Custom field parsing', () {
    test('parse monetary keeps original format', () {
      final cf = CustomField(id: 1, name: 'Amount', dataType: CustomFieldType.monetary);
      expect(parseCustomFieldValueText(cf, 'EUR29.99'), 'EUR29.99');
    });

    test('parse integer parses int', () {
      final cf = CustomField(id: 2, name: 'Count', dataType: CustomFieldType.integer);
      expect(parseCustomFieldValueText(cf, '42'), 42);
      expect(parseCustomFieldValueText(cf, 'abc'), isNull);
    });

    test('parse float parses double', () {
      final cf = CustomField(id: 3, name: 'Ratio', dataType: CustomFieldType.float);
      expect(parseCustomFieldValueText(cf, '3.14'), 3.14);
      expect(parseCustomFieldValueText(cf, 'invalid'), isNull);
    });

    test('parse boolean interprets truthy values', () {
      final cf = CustomField(id: 4, name: 'Active', dataType: CustomFieldType.boolean);
      expect(parseCustomFieldValueText(cf, 'true'), isTrue);
      expect(parseCustomFieldValueText(cf, '1'), isTrue);
      expect(parseCustomFieldValueText(cf, 'yes'), isTrue);
      expect(parseCustomFieldValueText(cf, 'false'), isFalse);
    });

    test('parse select maps label to id', () {
      final cf = CustomField(
        id: 5,
        name: 'Priority',
        dataType: CustomFieldType.select,
        extraData: {'select_options': [
          {'id': 'l', 'label': 'Low'},
          {'id': 'h', 'label': 'High'},
        ]},
      );
      expect(parseCustomFieldValueText(cf, 'Low'), 'l');
      expect(parseCustomFieldValueText(cf, 'High'), 'h');
    });

    test('parse null from empty string', () {
      final cf = CustomField(id: 6, name: 'Test', dataType: CustomFieldType.string);
      expect(parseCustomFieldValueText(cf, ''), isNull);
      expect(parseCustomFieldValueText(cf, '   '), isNull);
    });

    test('parse url preserves string', () {
      final cf = CustomField(id: 7, name: 'URL', dataType: CustomFieldType.url);
      expect(parseCustomFieldValueText(cf, 'https://example.com'), 'https://example.com');
    });
  });
}
