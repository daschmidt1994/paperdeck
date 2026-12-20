import 'package:flutter_test/flutter_test.dart';
import 'package:paperdeck/core/api/document_query.dart';
import 'package:paperdeck/core/api/models.dart';
import 'package:paperdeck/core/data/document_filter.dart';
import 'package:paperdeck/core/storage/app_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DocumentQuery', () {
    test('empty query produces no parameters except ordering', () {
      final q = const DocumentQuery();
      final params = q.toQueryParameters();
      expect(params['title_content'], isNull);
      expect(params['text'], isNull);
      expect(params['query'], isNull);
      // Sort defaults to -created
      expect(params['ordering'], '-created');
    });

    test('text with fullText:false uses title_content', () {
      final q = const DocumentQuery(text: 'hello', fullText: false);
      final params = q.toQueryParameters(apiVersion: 10);
      expect(params['title_content'], 'hello');
    });

    test('text with fullText:true uses text param on API ≥10', () {
      final q = const DocumentQuery(text: 'hello', fullText: true);
      final params = q.toQueryParameters(apiVersion: 10);
      expect(params['text'], 'hello');
      expect(params['title_content'], isNull);
    });

    test('text with fullText:true uses query param on API <10', () {
      final q = const DocumentQuery(text: 'hello', fullText: true);
      final params = q.toQueryParameters(apiVersion: 9);
      expect(params['query'], 'hello');
      expect(params['title_content'], isNull);
    });

    test('tagIds all matches use tags__id__all', () {
      final q = const DocumentQuery(tagIds: {1, 2}, tagMatch: TagMatch.all);
      final params = q.toQueryParameters();
      expect(params['tags__id__all'], '1,2');
    });

    test('tagIds any matches use tags__id__in', () {
      final q = const DocumentQuery(tagIds: {3, 4}, tagMatch: TagMatch.any);
      final params = q.toQueryParameters();
      expect(params['tags__id__in'], '3,4');
    });

    test('excludedTagIds use tags__id__none', () {
      final q = const DocumentQuery(excludedTagIds: {5});
      final params = q.toQueryParameters();
      expect(params['tags__id__none'], '5');
    });

    test('withoutTags sets is_tagged=0', () {
      final q = const DocumentQuery(withoutTags: true);
      final params = q.toQueryParameters();
      expect(params['is_tagged'], 0);
    });

    test('correspondentIds use correspondent__id__in', () {
      final q = const DocumentQuery(correspondentIds: {7});
      final params = q.toQueryParameters();
      expect(params['correspondent__id__in'], '7');
    });

    test('withoutCorrespondent sets correspondent__isnull=1', () {
      final q = const DocumentQuery(withoutCorrespondent: true);
      final params = q.toQueryParameters();
      expect(params['correspondent__isnull'], 1);
    });

    test('date ranges produce correct params', () {
      final from = DateTime(2023, 1, 1);
      final to = DateTime(2023, 12, 31);
      final q = const DocumentQuery().copyWith(
        createdFrom: from,
        createdTo: to,
      );
      final params = q.toQueryParameters();
      expect(params['created__date__gte'], '2023-01-01');
      expect(params['created__date__lte'], '2023-12-31');
    });

    test('ASN parameter', () {
      final q = const DocumentQuery(asn: 42);
      final params = q.toQueryParameters();
      expect(params['archive_serial_number'], 42);
    });

    test('customFieldQuery passes through', () {
      final q = const DocumentQuery(customFieldQuery: r'["Amount","gt",100]');
      final params = q.toQueryParameters();
      expect(params['custom_field_query'], r'["Amount","gt",100]');
    });

    test('sort ordering applied correctly', () {
      final q = const DocumentQuery(
        sortField: SortField.title,
        sortReverse: false,
      );
      final params = q.toQueryParameters();
      expect(params['ordering'], 'title');
    });

    test('score sort only when fullText with text or moreLikeId', () {
      final q = DocumentQuery(
        text: 'test',
        fullText: true,
        sortField: SortField.score,
      );
      final params = q.toQueryParameters();
      expect(params.containsKey('ordering'), false);
      expect(params['text'], 'test');
    });

    test('activeFilterCount counts non-empty filters', () {
      final q1 = const DocumentQuery();
      expect(q1.activeFilterCount, 0);
      expect(q1.isFiltered, false);

      final q2 = const DocumentQuery(text: 'hello');
      expect(q2.isFiltered, true);

      final q3 = const DocumentQuery(tagIds: {1});
      expect(q3.activeFilterCount, greaterThan(0));

      final q4 = const DocumentQuery(withoutCorrespondent: true);
      expect(q4.activeFilterCount, greaterThan(0));

      final q5 = const DocumentQuery(asn: 42);
      expect(q5.activeFilterCount, greaterThan(0));
    });

    test('cacheKey is stable', () {
      final q1 = const DocumentQuery(
        text: 'test',
        sortField: SortField.created,
      );
      final q2 = const DocumentQuery(
        text: 'test',
        sortField: SortField.created,
      );
      expect(q1.cacheKey, equals(q2.cacheKey));
      expect(q1, equals(q2));
    });

    test('cacheKey differs between queries', () {
      final q1 = const DocumentQuery(text: 'hello');
      final q2 = const DocumentQuery(text: 'world');
      expect(q1.cacheKey, isNot(equals(q2.cacheKey)));
    });

    test('cache keys ignore selection order and escape text that resembles another filter', () {
      expect(
        const DocumentQuery(tagIds: {2, 1}),
        const DocumentQuery(tagIds: {1, 2}),
      );
      const text = DocumentQuery(text: 'a&title_content=b', fullText: true);
      expect(text.cacheKey, contains('%26title_content%3D'));
    });

    test(
      'saved searches keep their scope until the user types a new query',
      () {
        for (final entry in {
          0: 'title__icontains',
          1: 'content__icontains',
          19: 'title_content',
          20: 'query',
          48: 'title_search',
          49: 'text',
        }.entries) {
          final q = DocumentQuery.fromSavedView(
            SavedView(
              id: 1,
              name: 'Search',
              filterRules: [FilterRule(entry.key, 'term')],
            ),
          );
          expect(q.copyWith(asn: 2).toQueryParameters()[entry.value], 'term');
          expect(
            q
                .copyWith(text: 'new', fullText: false)
                .toQueryParameters()['title_content'],
            'new',
          );
        }
      },
    );

    test('fromSavedView converts basic rules', () {
      final view = SavedView(
        id: 1,
        name: 'Test View',
        sortField: 'created',
        sortReverse: true,
        filterRules: const [
          FilterRule(0, 'some text'), // text rule
          FilterRule(6, '5'), // tag rule
          FilterRule(3, '7'), // correspondent rule
        ],
      );
      final unsupported = <int>[];
      final q = DocumentQuery.fromSavedView(view, unsupported: unsupported);
      expect(q.text, 'some text');
      expect(q.tagIds, contains(5));
      expect(q.correspondentIds, contains(7));
    });

    test('copyWith preserves unchanged fields', () {
      final q = const DocumentQuery(text: 'old');
      final nq = q.copyWith(fullText: true);
      expect(nq.text, 'old');
      expect(nq.fullText, true);
    });
  });

  group('DocumentQueryNotifier', () {
    late ProviderContainer container;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
    });
    tearDown(() => container.dispose());

    test('set replaces state', () {
      final notifier = container.read(documentQueryProvider.notifier);
      const newQ = DocumentQuery(text: 'search term');
      notifier.set(newQ);
      final q = container.read(documentQueryProvider);
      expect(q.text, 'search term');
    });

    test('update applies transformation', () {
      final notifier = container.read(documentQueryProvider.notifier);
      notifier.update((q) => q.copyWith(asn: 99));
      final q = container.read(documentQueryProvider);
      expect(q.asn, 99);
    });

    test('reset clears filters but keeps sort field name consistent', () {
      final notifier = container.read(documentQueryProvider.notifier);
      notifier.update((q) => q.copyWith(text: 'temp'));
      notifier.reset();
      final q = container.read(documentQueryProvider);
      expect(q.text, isEmpty);
      expect(q.sortField, SortField.created);
    });
  });
}
