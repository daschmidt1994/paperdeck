import 'models.dart';

enum SortField {
  created('created'),
  added('added'),
  modified('modified'),
  title('title'),
  correspondent('correspondent__name'),
  documentType('document_type__name'),
  asn('archive_serial_number'),
  pageCount('page_count'),
  score('score');

  const SortField(this.apiName);
  final String apiName;

  static SortField fromApi(String? v) =>
      SortField.values.firstWhere((e) => e.apiName == v, orElse: () => SortField.created);
}

/// How tag ids in [DocumentQuery.tagIds] are combined.
enum TagMatch { all, any }

/// Saved views can narrow text matching beyond the two search bars.
enum SavedTextMode { titleContains, contentContains, titleSearch, advanced }

/// Tri-state for "has none of this kind" filters.
enum NullFilter { any, isNull }

/// Immutable filter/sort state of the document list, translated 1:1 into documented query parameters of
/// `GET /api/documents/`.
class DocumentQuery {
  const DocumentQuery({
    this.text = '',
    this.fullText = false,
    this.savedTextMode,
    this.tagIds = const {},
    this.tagMatch = TagMatch.all,
    this.excludedTagIds = const {},
    this.correspondentIds = const {},
    this.documentTypeIds = const {},
    this.storagePathIds = const {},
    this.withoutCorrespondent = false,
    this.withoutDocumentType = false,
    this.withoutTags = false,
    this.inInbox,
    this.createdFrom,
    this.createdTo,
    this.addedFrom,
    this.addedTo,
    this.asn,
    this.moreLikeId,
    this.customFieldQuery,
    this.sortField = SortField.created,
    this.sortReverse = true,
  });

  final String text;

  /// true = Paperless full text (Whoosh/Tantivy) search; false = title & content contains.
  final bool fullText;
  final SavedTextMode? savedTextMode;
  final Set<int> tagIds;
  final TagMatch tagMatch;
  final Set<int> excludedTagIds;
  final Set<int> correspondentIds;
  final Set<int> documentTypeIds;
  final Set<int> storagePathIds;
  final bool withoutCorrespondent;
  final bool withoutDocumentType;
  final bool withoutTags;
  final bool? inInbox;
  final DateTime? createdFrom;
  final DateTime? createdTo;
  final DateTime? addedFrom;
  final DateTime? addedTo;
  final int? asn;
  final int? moreLikeId;

  /// Raw `custom_field_query` JSON (documented Paperless syntax), e.g. `["Amount","gt",100]`.
  final String? customFieldQuery;
  final SortField sortField;
  final bool sortReverse;

  static const empty = DocumentQuery();

  bool get isFiltered => activeFilterCount > 0 || text.isNotEmpty;

  int get activeFilterCount => [
    tagIds.isNotEmpty,
    excludedTagIds.isNotEmpty,
    correspondentIds.isNotEmpty || withoutCorrespondent,
    documentTypeIds.isNotEmpty || withoutDocumentType,
    storagePathIds.isNotEmpty,
    withoutTags,
    inInbox != null,
    createdFrom != null || createdTo != null,
    addedFrom != null || addedTo != null,
    asn != null,
    moreLikeId != null,
    customFieldQuery != null,
  ].where((b) => b).length;

  Map<String, dynamic> toQueryParameters({int apiVersion = 10}) {
    final p = <String, dynamic>{};
    final t = text.trim();
    if (moreLikeId != null) {
      p['more_like_id'] = moreLikeId;
    } else if (t.isNotEmpty) {
      if (savedTextMode != null) {
        final key = switch (savedTextMode!) {
          SavedTextMode.titleContains => 'title__icontains',
          SavedTextMode.contentContains => 'content__icontains',
          SavedTextMode.titleSearch => apiVersion >= 10 ? 'title_search' : 'title__icontains',
          SavedTextMode.advanced => 'query',
        };
        p[key] = t;
      } else if (fullText) {
        // Paperless 3.x (API ≥ 10, Tantivy) has a forgiving `text` parameter next to the advanced `query`
        // syntax; 2.x (Whoosh) only knows `query`.
        p[apiVersion >= 10 ? 'text' : 'query'] = t;
      } else {
        p['title_content'] = t;
      }
    }
    String ids(Set<int> values) => (values.toList()..sort()).join(',');
    if (tagIds.isNotEmpty) p[tagMatch == TagMatch.all ? 'tags__id__all' : 'tags__id__in'] = ids(tagIds);
    if (excludedTagIds.isNotEmpty) p['tags__id__none'] = ids(excludedTagIds);
    if (withoutTags) p['is_tagged'] = 0;
    if (withoutCorrespondent) {
      p['correspondent__isnull'] = 1;
    } else if (correspondentIds.isNotEmpty) {
      p['correspondent__id__in'] = ids(correspondentIds);
    }
    if (withoutDocumentType) {
      p['document_type__isnull'] = 1;
    } else if (documentTypeIds.isNotEmpty) {
      p['document_type__id__in'] = ids(documentTypeIds);
    }
    if (storagePathIds.isNotEmpty) p['storage_path__id__in'] = ids(storagePathIds);
    // Paperless InboxFilter accepts only the lowercase strings true and false (1/0 are silently ignored).
    if (inInbox != null) p['is_in_inbox'] = inInbox.toString();
    if (createdFrom != null) p['created__date__gte'] = ymd(createdFrom!);
    if (createdTo != null) p['created__date__lte'] = ymd(createdTo!);
    if (addedFrom != null) p['added__date__gte'] = ymd(addedFrom!);
    if (addedTo != null) p['added__date__lte'] = ymd(addedTo!);
    if (asn != null) p['archive_serial_number'] = asn;
    if (customFieldQuery != null) p['custom_field_query'] = customFieldQuery;
    final useScore = (fullText && t.isNotEmpty) || moreLikeId != null;
    if (!(useScore && sortField == SortField.score)) {
      final field = sortField == SortField.score ? SortField.created.apiName : sortField.apiName;
      p['ordering'] = sortReverse ? '-$field' : field;
    }
    return p;
  }

  /// Applies the filter rules of a Paperless saved view (rule types documented in the API schema's
  /// `RuleTypeEnum`). Rules this client cannot express are ignored and reported in [unsupported].
  static DocumentQuery fromSavedView(SavedView view, {List<int>? unsupported}) {
    var q = DocumentQuery(sortField: SortField.fromApi(view.sortField), sortReverse: view.sortReverse);
    final tags = <int>{};
    final anyTags = <int>{};
    final noTags = <int>{};
    final corr = <int>{};
    final types = <int>{};
    final paths = <int>{};
    for (final r in view.filterRules) {
      final v = r.value;
      final id = int.tryParse(v ?? '');
      final date = v == null ? null : DateTime.tryParse(v);
      switch (r.ruleType) {
        case 0 || 1 || 19 || 20 || 48 || 49:
          if (q.text.isNotEmpty) unsupported?.add(r.ruleType);
          q = q.copyWith(
            text: v ?? '',
            fullText: const {20, 48, 49}.contains(r.ruleType),
            savedTextMode: switch (r.ruleType) {
              0 => SavedTextMode.titleContains,
              1 => SavedTextMode.contentContains,
              20 => SavedTextMode.advanced,
              48 => SavedTextMode.titleSearch,
              _ => null,
            },
          );
        case 2 when id != null:
          q = q.copyWith(asn: id);
        case 3 || 26 when id != null:
          corr.add(id);
        case 3 || 26 when v == null:
          q = q.copyWith(withoutCorrespondent: true);
        case 4 || 28 when id != null:
          types.add(id);
        case 4 || 28 when v == null:
          q = q.copyWith(withoutDocumentType: true);
        case 25 || 30 when id != null:
          paths.add(id);
        case 5:
          q = q.copyWith(inInbox: v != 'false' && v != '0');
        case 6 when id != null:
          tags.add(id);
        // Rule 21 has no corresponding list parameter in the API v10 schema.
        case 21:
          unsupported?.add(r.ruleType);
        case 22 when id != null:
          anyTags.add(id);
        case 17 when id != null:
          noTags.add(id);
        case 7:
          if (v == 'false' || v == '0') {
            q = q.copyWith(withoutTags: true);
          } else {
            unsupported?.add(r.ruleType);
          }
        case 8 || 43 when date != null:
          q = q.copyWith(createdTo: date);
        case 9 || 44 when date != null:
          q = q.copyWith(createdFrom: date);
        case 13 || 45 when date != null:
          q = q.copyWith(addedTo: date);
        case 14 || 46 when date != null:
          q = q.copyWith(addedFrom: date);
        case 42 when v != null:
          q = q.copyWith(customFieldQuery: v);
        default:
          unsupported?.add(r.ruleType);
      }
    }
    if (tags.isNotEmpty && anyTags.isNotEmpty) unsupported?.add(22);
    return q.copyWith(
      tagIds: tags.isNotEmpty ? tags : anyTags,
      tagMatch: tags.isNotEmpty ? TagMatch.all : TagMatch.any,
      excludedTagIds: noTags,
      correspondentIds: corr,
      documentTypeIds: types,
      storagePathIds: paths,
    );
  }

  DocumentQuery copyWith({
    String? text,
    bool? fullText,
    SavedTextMode? savedTextMode,
    Set<int>? tagIds,
    TagMatch? tagMatch,
    Set<int>? excludedTagIds,
    Set<int>? correspondentIds,
    Set<int>? documentTypeIds,
    Set<int>? storagePathIds,
    bool? withoutCorrespondent,
    bool? withoutDocumentType,
    bool? withoutTags,
    Object? inInbox = _keep,
    Object? createdFrom = _keep,
    Object? createdTo = _keep,
    Object? addedFrom = _keep,
    Object? addedTo = _keep,
    Object? asn = _keep,
    Object? moreLikeId = _keep,
    Object? customFieldQuery = _keep,
    SortField? sortField,
    bool? sortReverse,
  }) => DocumentQuery(
    text: text ?? this.text,
    fullText: fullText ?? this.fullText,
    savedTextMode: text == null && fullText == null ? savedTextMode ?? this.savedTextMode : savedTextMode,
    tagIds: tagIds ?? this.tagIds,
    tagMatch: tagMatch ?? this.tagMatch,
    excludedTagIds: excludedTagIds ?? this.excludedTagIds,
    correspondentIds: correspondentIds ?? this.correspondentIds,
    documentTypeIds: documentTypeIds ?? this.documentTypeIds,
    storagePathIds: storagePathIds ?? this.storagePathIds,
    withoutCorrespondent: withoutCorrespondent ?? this.withoutCorrespondent,
    withoutDocumentType: withoutDocumentType ?? this.withoutDocumentType,
    withoutTags: withoutTags ?? this.withoutTags,
    inInbox: identical(inInbox, _keep) ? this.inInbox : inInbox as bool?,
    createdFrom: identical(createdFrom, _keep) ? this.createdFrom : createdFrom as DateTime?,
    createdTo: identical(createdTo, _keep) ? this.createdTo : createdTo as DateTime?,
    addedFrom: identical(addedFrom, _keep) ? this.addedFrom : addedFrom as DateTime?,
    addedTo: identical(addedTo, _keep) ? this.addedTo : addedTo as DateTime?,
    asn: identical(asn, _keep) ? this.asn : asn as int?,
    moreLikeId: identical(moreLikeId, _keep) ? this.moreLikeId : moreLikeId as int?,
    customFieldQuery: identical(customFieldQuery, _keep) ? this.customFieldQuery : customFieldQuery as String?,
    sortField: sortField ?? this.sortField,
    sortReverse: sortReverse ?? this.sortReverse,
  );

  /// Stable key for caching a result page of this query.
  String get cacheKey {
    final params = toQueryParameters();
    final keys = params.keys.toList()..sort();
    return keys.map((k) => '$k=${Uri.encodeQueryComponent(params[k].toString())}').join('&');
  }

  @override
  bool operator ==(Object other) => other is DocumentQuery && other.cacheKey == cacheKey && other.fullText == fullText;

  @override
  int get hashCode => cacheKey.hashCode;
}

const Object _keep = Object();
