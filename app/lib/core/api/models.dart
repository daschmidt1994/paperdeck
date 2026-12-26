// Data classes for the Paperless-ngx REST API (contract: docs/research/paperless-ngx-3.6.2-openapi.json).
// Parsing is lenient: unknown fields are ignored and optional fields may be missing on older servers.

int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : (v is String ? int.tryParse(v) : null));
String? _str(Object? v) => v?.toString();
DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
List<int> _ints(Object? v) => v is List ? v.map(_int).whereType<int>().toList() : const [];

class Paginated<T> {
  const Paginated({required this.count, required this.results, this.next, this.all = const []});

  final int count;
  final List<T> results;
  final String? next;

  /// `all` contains every matching id (documents endpoint only).
  final List<int> all;

  bool get hasMore => next != null;

  static Paginated<T> fromJson<T>(Map<String, dynamic> json, T Function(Map<String, dynamic>) item) {
    final raw = (json['results'] as List?) ?? const [];
    return Paginated(
      count: _int(json['count']) ?? raw.length,
      next: _str(json['next']),
      all: _ints(json['all']),
      results: raw.whereType<Map<String, dynamic>>().map(item).toList(),
    );
  }
}

/// Matching algorithms shared by tags, correspondents, document types and storage paths.
enum MatchingAlgorithm {
  none(0),
  any(1),
  all(2),
  literal(3),
  regex(4),
  fuzzy(5),
  auto(6);

  const MatchingAlgorithm(this.value);
  final int value;

  static MatchingAlgorithm fromValue(Object? v) =>
      MatchingAlgorithm.values.firstWhere((e) => e.value == _int(v), orElse: () => MatchingAlgorithm.auto);
}

enum LabelKind { tag, correspondent, documentType, storagePath }

extension LabelKindApi on LabelKind {
  String get endpoint => switch (this) {
    LabelKind.tag => 'tags',
    LabelKind.correspondent => 'correspondents',
    LabelKind.documentType => 'document_types',
    LabelKind.storagePath => 'storage_paths',
  };
}

/// Common shape of tags, correspondents, document types and storage paths.
class Label {
  const Label({
    required this.kind,
    required this.id,
    required this.name,
    this.slug = '',
    this.match = '',
    this.matchingAlgorithm = MatchingAlgorithm.auto,
    this.isInsensitive = true,
    this.documentCount = 0,
    this.owner,
    this.userCanChange = true,
    this.color,
    this.textColor,
    this.isInboxTag = false,
    this.parent,
    this.path,
    this.lastCorrespondence,
  });

  final LabelKind kind;
  final int id;
  final String name;
  final String slug;
  final String match;
  final MatchingAlgorithm matchingAlgorithm;
  final bool isInsensitive;
  final int documentCount;
  final int? owner;
  final bool userCanChange;

  // Tag only
  final String? color;
  final String? textColor;
  final bool isInboxTag;
  final int? parent;

  // Storage path only
  final String? path;

  // Correspondent only
  final DateTime? lastCorrespondence;

  factory Label.fromJson(LabelKind kind, Map<String, dynamic> j) => Label(
    kind: kind,
    id: _int(j['id']) ?? 0,
    name: _str(j['name']) ?? '',
    slug: _str(j['slug']) ?? '',
    match: _str(j['match']) ?? '',
    matchingAlgorithm: MatchingAlgorithm.fromValue(j['matching_algorithm']),
    isInsensitive: j['is_insensitive'] != false,
    documentCount: _int(j['document_count']) ?? 0,
    owner: _int(j['owner']),
    userCanChange: j['user_can_change'] != false,
    color: _str(j['color']),
    textColor: _str(j['text_color']),
    isInboxTag: j['is_inbox_tag'] == true,
    parent: _int(j['parent']),
    path: _str(j['path']),
    lastCorrespondence: _date(j['last_correspondence']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'slug': slug,
    'match': match,
    'matching_algorithm': matchingAlgorithm.value,
    'is_insensitive': isInsensitive,
    'document_count': documentCount,
    'owner': owner,
    'user_can_change': userCanChange,
    if (kind == LabelKind.tag) ...{
      'color': color,
      'text_color': textColor,
      'is_inbox_tag': isInboxTag,
      'parent': parent,
    },
    if (kind == LabelKind.storagePath) 'path': path,
    if (kind == LabelKind.correspondent) 'last_correspondence': lastCorrespondence?.toUtc().toIso8601String(),
  };

  /// Body for POST/PATCH. Read-only fields are left out.
  Map<String, dynamic> toWriteJson() => {
    'name': name,
    'match': match,
    'matching_algorithm': matchingAlgorithm.value,
    'is_insensitive': isInsensitive,
    if (kind == LabelKind.tag) ...{'color': color ?? '#a6cee3', 'is_inbox_tag': isInboxTag, 'parent': parent},
    if (kind == LabelKind.storagePath) 'path': path ?? '',
  };

  Label copyWith({
    String? name,
    String? match,
    MatchingAlgorithm? matchingAlgorithm,
    bool? isInsensitive,
    String? color,
    bool? isInboxTag,
    String? path,
  }) => Label(
    kind: kind,
    id: id,
    name: name ?? this.name,
    slug: slug,
    match: match ?? this.match,
    matchingAlgorithm: matchingAlgorithm ?? this.matchingAlgorithm,
    isInsensitive: isInsensitive ?? this.isInsensitive,
    documentCount: documentCount,
    owner: owner,
    userCanChange: userCanChange,
    color: color ?? this.color,
    textColor: textColor,
    isInboxTag: isInboxTag ?? this.isInboxTag,
    parent: parent,
    path: path ?? this.path,
    lastCorrespondence: lastCorrespondence,
  );
}

enum CustomFieldType {
  string,
  url,
  date,
  boolean,
  integer,
  float,
  monetary,
  documentlink,
  select,
  longtext;

  static CustomFieldType fromName(Object? v) =>
      CustomFieldType.values.firstWhere((e) => e.name == v, orElse: () => CustomFieldType.string);
}

class SelectOption {
  const SelectOption({required this.id, required this.label});
  final String id;
  final String label;
}

class CustomField {
  const CustomField({
    required this.id,
    required this.name,
    required this.dataType,
    this.extraData = const {},
    this.documentCount = 0,
  });

  final int id;
  final String name;
  final CustomFieldType dataType;
  final Map<String, dynamic> extraData;
  final int documentCount;

  /// Options of a `select` field. Paperless ≥ 2.15 stores `{id, label}` objects, older servers plain strings
  /// (then the value stored in a document is the option index).
  List<SelectOption> get selectOptions {
    final raw = extraData['select_options'];
    if (raw is! List) return const [];
    return [
      for (var i = 0; i < raw.length; i++)
        if (raw[i] is Map)
          SelectOption(id: _str((raw[i] as Map)['id']) ?? '$i', label: _str((raw[i] as Map)['label']) ?? '')
        else if (raw[i] != null)
          SelectOption(id: '$i', label: raw[i].toString()),
    ];
  }

  String? get defaultCurrency => _str(extraData['default_currency']);

  factory CustomField.fromJson(Map<String, dynamic> j) => CustomField(
    id: _int(j['id']) ?? 0,
    name: _str(j['name']) ?? '',
    dataType: CustomFieldType.fromName(j['data_type']),
    extraData: (j['extra_data'] is Map) ? Map<String, dynamic>.from(j['extra_data'] as Map) : const {},
    documentCount: _int(j['document_count']) ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'data_type': dataType.name,
    'extra_data': extraData,
    'document_count': documentCount,
  };
}

class CustomFieldValue {
  const CustomFieldValue({required this.field, this.value});
  final int field;
  final Object? value;

  factory CustomFieldValue.fromJson(Map<String, dynamic> j) =>
      CustomFieldValue(field: _int(j['field']) ?? 0, value: j['value']);

  Map<String, dynamic> toJson() => {'field': field, 'value': value};
}

class Note {
  const Note({required this.id, required this.note, this.created, this.user});
  final int id;
  final String note;
  final DateTime? created;
  final String? user;

  factory Note.fromJson(Map<String, dynamic> j) {
    final u = j['user'];
    return Note(
      id: _int(j['id']) ?? 0,
      note: _str(j['note']) ?? '',
      created: _date(j['created']),
      user: u is Map ? (_str(u['username']) ?? _str(u['id'])) : _str(u),
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'note': note, 'created': created?.toUtc().toIso8601String(), 'user': user};
}

class Document {
  const Document({
    required this.id,
    required this.title,
    this.correspondent,
    this.documentType,
    this.storagePath,
    this.tags = const [],
    this.content,
    this.created,
    this.modified,
    this.added,
    this.archiveSerialNumber,
    this.originalFileName,
    this.archivedFileName,
    this.owner,
    this.userCanChange = true,
    this.notes = const [],
    this.customFields = const [],
    this.pageCount,
    this.mimeType,
    this.searchHit,
  });

  final int id;
  final String title;
  final int? correspondent;
  final int? documentType;
  final int? storagePath;
  final List<int> tags;
  final String? content;
  final DateTime? created;
  final DateTime? modified;
  final DateTime? added;
  final int? archiveSerialNumber;
  final String? originalFileName;
  final String? archivedFileName;
  final int? owner;
  final bool userCanChange;
  final List<Note> notes;
  final List<CustomFieldValue> customFields;
  final int? pageCount;
  final String? mimeType;

  /// Present for full text search results (`__search_hit__`).
  final SearchHit? searchHit;

  bool get hasArchive => archivedFileName != null && archivedFileName!.isNotEmpty;
  bool get isPdf => mimeType == 'application/pdf' || hasArchive;

  factory Document.fromJson(Map<String, dynamic> j) {
    // `created` is a date (YYYY-MM-DD) on API ≥ 9 and a datetime before; parse both as local dates.
    final created = _str(j['created_date']) ?? _str(j['created']);
    final hit = j['__search_hit__'];
    return Document(
      id: _int(j['id']) ?? 0,
      title: _str(j['title']) ?? '',
      correspondent: _int(j['correspondent']),
      documentType: _int(j['document_type']),
      storagePath: _int(j['storage_path']),
      tags: _ints(j['tags']),
      content: _str(j['content']),
      created: created == null ? null : DateTime.tryParse(created.length >= 10 ? created.substring(0, 10) : created),
      modified: _date(j['modified']),
      added: _date(j['added']),
      archiveSerialNumber: _int(j['archive_serial_number']),
      originalFileName: _str(j['original_file_name']),
      archivedFileName: _str(j['archived_file_name']),
      owner: _int(j['owner']),
      userCanChange: j['user_can_change'] != false,
      notes: (j['notes'] is List)
          ? (j['notes'] as List).whereType<Map<String, dynamic>>().map(Note.fromJson).toList()
          : const [],
      customFields: (j['custom_fields'] is List)
          ? (j['custom_fields'] as List).whereType<Map<String, dynamic>>().map(CustomFieldValue.fromJson).toList()
          : const [],
      pageCount: _int(j['page_count']),
      mimeType: _str(j['mime_type']),
      searchHit: hit is Map<String, dynamic> ? SearchHit.fromJson(hit) : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'correspondent': correspondent,
    'document_type': documentType,
    'storage_path': storagePath,
    'tags': tags,
    'content': content,
    'created_date': created == null ? null : _ymd(created!),
    'modified': modified?.toUtc().toIso8601String(),
    'added': added?.toUtc().toIso8601String(),
    'archive_serial_number': archiveSerialNumber,
    'original_file_name': originalFileName,
    'archived_file_name': archivedFileName,
    'owner': owner,
    'user_can_change': userCanChange,
    'notes': notes.map((n) => n.toJson()).toList(),
    'custom_fields': customFields.map((c) => c.toJson()).toList(),
    'page_count': pageCount,
    'mime_type': mimeType,
  };
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Formats a date the way Paperless expects it in filters and `created`.
String ymd(DateTime d) => _ymd(d);

class SearchHit {
  const SearchHit({this.score, this.highlights, this.rank});
  final double? score;
  final String? highlights;
  final int? rank;

  factory SearchHit.fromJson(Map<String, dynamic> j) => SearchHit(
    score: (j['score'] as num?)?.toDouble(),
    highlights: _str(j['highlights']),
    rank: _int(j['rank']),
  );
}

class FilterRule {
  const FilterRule(this.ruleType, this.value);
  final int ruleType;
  final String? value;

  factory FilterRule.fromJson(Map<String, dynamic> j) => FilterRule(_int(j['rule_type']) ?? -1, _str(j['value']));
  Map<String, dynamic> toJson() => {'rule_type': ruleType, 'value': value};
}

class SavedView {
  const SavedView({
    required this.id,
    required this.name,
    this.sortField,
    this.sortReverse = false,
    this.filterRules = const [],
    this.pageSize,
    this.icon,
  });

  final int id;
  final String name;
  final String? sortField;
  final bool sortReverse;
  final List<FilterRule> filterRules;
  final int? pageSize;
  final String? icon;

  factory SavedView.fromJson(Map<String, dynamic> j) => SavedView(
    id: _int(j['id']) ?? 0,
    name: _str(j['name']) ?? '',
    sortField: _str(j['sort_field']),
    sortReverse: j['sort_reverse'] == true,
    filterRules: (j['filter_rules'] is List)
        ? (j['filter_rules'] as List).whereType<Map<String, dynamic>>().map(FilterRule.fromJson).toList()
        : const [],
    pageSize: _int(j['page_size']),
    icon: _str(j['icon']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'sort_field': sortField,
    'sort_reverse': sortReverse,
    'filter_rules': filterRules.map((r) => r.toJson()).toList(),
    'page_size': pageSize,
    'icon': icon,
  };
}

class MimeCount {
  const MimeCount(this.mimeType, this.count);
  final String mimeType;
  final int count;
}

class Statistics {
  const Statistics({
    required this.documentsTotal,
    required this.documentsInbox,
    this.inboxTags = const [],
    this.fileTypes = const [],
    this.characterCount = 0,
    this.tagCount = 0,
    this.correspondentCount = 0,
    this.documentTypeCount = 0,
    this.storagePathCount = 0,
  });

  final int documentsTotal;
  final int? documentsInbox;
  final List<int> inboxTags;
  final List<MimeCount> fileTypes;
  final int characterCount;
  final int tagCount;
  final int correspondentCount;
  final int documentTypeCount;
  final int storagePathCount;

  factory Statistics.fromJson(Map<String, dynamic> j) {
    final inboxTags = _ints(j['inbox_tags']);
    final single = _int(j['inbox_tag']);
    return Statistics(
      documentsTotal: _int(j['documents_total']) ?? 0,
      documentsInbox: _int(j['documents_inbox']),
      inboxTags: inboxTags.isNotEmpty ? inboxTags : [?single],
      fileTypes: (j['document_file_type_counts'] is List)
          ? (j['document_file_type_counts'] as List)
                .whereType<Map>()
                .map((m) => MimeCount(_str(m['mime_type']) ?? '', _int(m['mime_type_count']) ?? 0))
                .toList()
          : const [],
      characterCount: _int(j['character_count']) ?? 0,
      tagCount: _int(j['tag_count']) ?? 0,
      correspondentCount: _int(j['correspondent_count']) ?? 0,
      documentTypeCount: _int(j['document_type_count']) ?? 0,
      storagePathCount: _int(j['storage_path_count']) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'documents_total': documentsTotal,
    'documents_inbox': documentsInbox,
    'inbox_tags': inboxTags,
    'document_file_type_counts': [
      for (final f in fileTypes) {'mime_type': f.mimeType, 'mime_type_count': f.count},
    ],
    'character_count': characterCount,
    'tag_count': tagCount,
    'correspondent_count': correspondentCount,
    'document_type_count': documentTypeCount,
    'storage_path_count': storagePathCount,
  };
}

enum TaskStatus { pending, started, success, failure, revoked, unknown }

/// A Paperless background task. API v10 uses lower-case `status` and `related_document_ids`,
/// older versions upper-case `status` and `related_document`; both are accepted.
class PaperlessTask {
  const PaperlessTask({
    required this.id,
    required this.taskId,
    required this.status,
    this.fileName,
    this.typeDisplay,
    this.result,
    this.created,
    this.done,
    this.relatedDocumentIds = const [],
    this.acknowledged = false,
  });

  final int id;
  final String taskId;
  final TaskStatus status;
  final String? fileName;
  final String? typeDisplay;
  final String? result;
  final DateTime? created;
  final DateTime? done;
  final List<int> relatedDocumentIds;
  final bool acknowledged;

  bool get isFinished => status == TaskStatus.success || status == TaskStatus.failure || status == TaskStatus.revoked;

  factory PaperlessTask.fromJson(Map<String, dynamic> j) {
    final raw = (_str(j['status']) ?? '').toLowerCase();
    final status = TaskStatus.values.firstWhere((e) => e.name == raw, orElse: () => TaskStatus.unknown);
    final related = <int>[
      ..._ints(j['related_document_ids']),
      if (_int(j['related_document']) != null) _int(j['related_document'])!,
    ];
    final input = j['input_data'];
    String? fileName = _str(j['task_file_name']);
    if (fileName == null && input is Map) fileName = _str(input['filename']) ?? _str(input['original_file_name']);
    final resultData = j['result_data'];
    String? result = _str(j['result']);
    if (result == null && resultData is Map) {
      result = _str(resultData['error_message']) ?? _str(resultData['error']) ?? _str(resultData['message']);
    }
    return PaperlessTask(
      id: _int(j['id']) ?? 0,
      taskId: _str(j['task_id']) ?? '',
      status: status,
      fileName: fileName,
      typeDisplay: _str(j['task_type_display']),
      result: result,
      created: _date(j['date_created']),
      done: _date(j['date_done']),
      relatedDocumentIds: related,
      acknowledged: j['acknowledged'] == true,
    );
  }
}

class UserInfo {
  const UserInfo({required this.id, required this.username, this.isSuperuser = false});
  final int id;
  final String username;
  final bool isSuperuser;

  factory UserInfo.fromJson(Map<String, dynamic> j) => UserInfo(
    id: _int(j['id']) ?? 0,
    username: _str(j['username']) ?? '',
    isSuperuser: j['is_superuser'] == true,
  );
}

class ServerInfo {
  const ServerInfo({required this.apiVersion, this.serverVersion, this.user});
  final int apiVersion;
  final String? serverVersion;
  final UserInfo? user;
}

enum ShareFileVersion { archive, original }

class ShareLink {
  const ShareLink({required this.id, required this.slug, required this.created, this.expiration, this.fileVersion});

  final int id;
  final String slug;
  final DateTime created;
  final DateTime? expiration;
  final ShareFileVersion? fileVersion;

  factory ShareLink.fromJson(Map<String, dynamic> json) => ShareLink(
    id: json['id'] as int,
    slug: json['slug'] as String,
    created: DateTime.parse(json['created'] as String).toLocal(),
    expiration: _date(json['expiration']),
    fileVersion: ShareFileVersion.values.where((v) => v.name == json['file_version']).firstOrNull,
  );
}
