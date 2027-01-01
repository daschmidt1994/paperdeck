import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'api_exception.dart';
import 'document_query.dart';
import 'http_factory.dart';
import 'models.dart';
import 'pdf_operations.dart';

/// Highest Paperless-ngx REST API version this client understands. Lower versions are negotiated down.
const int kMaxApiVersion = 10;

/// Oldest API version with the endpoints Paperdeck relies on (custom fields, notes, tasks with ids).
const int kMinApiVersion = 3;

/// Thin, typed wrapper around the documented Paperless-ngx REST API.
class PaperlessClient {
  PaperlessClient({
    required this.baseUrl,
    required String token,
    this.apiVersion = kMaxApiVersion,
    this.serverVersion,
    Map<String, String> extraHeaders = const {},
    TlsOptions tls = const TlsOptions(),
    Dio? dio,
  }) : _probe = CertificateProbe(),
       _token = token {
    _dio = dio ?? createDio(baseUrl: baseUrl, tls: tls, probe: _probe);
    _dio.options.headers.addAll({
      ...extraHeaders,
      if (token.isNotEmpty) 'Authorization': 'Token $token',
      'Accept': 'application/json; version=$apiVersion',
    });
  }

  final String baseUrl;
  final int apiVersion;
  final String? serverVersion;
  final String _token;
  final CertificateProbe _probe;
  late final Dio _dio;

  Dio get dio => _dio;
  String get token => _token;

  /// Headers needed to load authenticated resources outside of this client (e.g. images).
  Map<String, String> get authHeaders => {
    for (final e in _dio.options.headers.entries)
      if (e.key != 'Accept') e.key: e.value.toString(),
  };

  Future<T> _wrap<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (e) {
      throw ApiException.from(e, certificateSha256: _probe.lastRejectedSha256);
    }
  }

  // ---------------------------------------------------------------- setup / auth

  /// Exchanges username + password for the user's API token (`POST /api/token/`).
  static Future<String> obtainToken({
    required String baseUrl,
    required String username,
    required String password,
    Map<String, String> extraHeaders = const {},
    TlsOptions tls = const TlsOptions(),
    CertificateProbe? probe,
  }) async {
    final p = probe ?? CertificateProbe();
    final dio = createDio(baseUrl: baseUrl, tls: tls, probe: p);
    try {
      final r = await dio.post<Map<String, dynamic>>(
        '/api/token/',
        data: {'username': username, 'password': password},
        options: Options(headers: {...extraHeaders, 'Accept': 'application/json'}),
      );
      final token = r.data?['token'] as String?;
      if (token == null || token.isEmpty) throw ApiException(ApiErrorKind.unauthorized);
      return token;
    } catch (e) {
      final ex = ApiException.from(e, certificateSha256: p.lastRejectedSha256);
      // Paperless answers wrong credentials with 400 {"non_field_errors": [...]}.
      if (ex.kind == ApiErrorKind.validation && ex.fieldErrors.containsKey('non_field_errors')) {
        throw ApiException(ApiErrorKind.unauthorized, statusCode: 400, message: ex.firstMessage);
      }
      throw ex;
    } finally {
      dio.close();
    }
  }

  /// Checks the token and negotiates the API version: a request without a version answers with the newest one
  /// in `X-Api-Version`; Paperdeck then uses `min(server, kMaxApiVersion)`.
  static Future<ServerInfo> probe({
    required String baseUrl,
    required String token,
    Map<String, String> extraHeaders = const {},
    TlsOptions tls = const TlsOptions(),
    CertificateProbe? probe,
  }) async {
    final p = probe ?? CertificateProbe();
    final dio = createDio(baseUrl: baseUrl, tls: tls, probe: p);
    try {
      final r = await dio.get<dynamic>(
        '/api/documents/',
        queryParameters: {'page_size': 1, 'fields': 'id'},
        options: Options(headers: {...extraHeaders, 'Authorization': 'Token $token', 'Accept': 'application/json'}),
      );
      if (r.data is! Map) {
        throw ApiException(ApiErrorKind.unsupported, message: 'Not a Paperless-ngx API response');
      }
      final serverMax = int.tryParse(r.headers.value('x-api-version') ?? '') ?? 1;
      final version = serverMax < kMaxApiVersion ? serverMax : kMaxApiVersion;
      if (version < kMinApiVersion) {
        throw ApiException(ApiErrorKind.unsupported, message: 'API version $serverMax');
      }
      UserInfo? user;
      try {
        final ui = await dio.get<Map<String, dynamic>>(
          '/api/ui_settings/',
          options: Options(
            headers: {...extraHeaders, 'Authorization': 'Token $token', 'Accept': 'application/json; version=$version'},
          ),
        );
        final u = ui.data?['user'];
        if (u is Map<String, dynamic>) user = UserInfo.fromJson(u);
      } on DioException {
        // ui_settings is optional for the connection test; user info is filled in later.
      }
      return ServerInfo(apiVersion: version, serverVersion: r.headers.value('x-version'), user: user);
    } catch (e) {
      throw ApiException.from(e, certificateSha256: p.lastRejectedSha256);
    } finally {
      dio.close();
    }
  }

  // ---------------------------------------------------------------- dashboard

  Future<Statistics> statistics() => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/statistics/');
    return Statistics.fromJson(r.data ?? const {});
  });

  Future<UserInfo?> currentUser() => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/ui_settings/');
    final u = r.data?['user'];
    return u is Map<String, dynamic> ? UserInfo.fromJson(u) : null;
  });

  // ---------------------------------------------------------------- documents

  Future<Paginated<Document>> documents(
    DocumentQuery query, {
    int page = 1,
    int pageSize = 25,
    bool truncateContent = true,
    bool summaryOnly = false,
    CancelToken? cancelToken,
  }) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/api/documents/',
      queryParameters: {
        ...query.toQueryParameters(apiVersion: apiVersion),
        'page': page,
        'page_size': pageSize,
        // List cards and original-file sharing do not require OCR, custom fields or notes.
        if (summaryOnly)
          'fields':
              'id,title,correspondent,document_type,tags,created,modified,archive_serial_number,'
              'original_file_name,archived_file_name,mime_type,user_can_change'
        else if (truncateContent)
          'truncate_content': true,
      },
      cancelToken: cancelToken,
    );
    return Paginated.fromJson(r.data ?? const {}, Document.fromJson);
  });

  /// Titles of the given documents (ids the user cannot see are simply missing from the result).
  Future<Map<int, String>> documentTitles(Set<int> ids, {CancelToken? cancelToken}) => _wrap(() async {
    if (ids.isEmpty) return const <int, String>{};
    final r = await _dio.get<Map<String, dynamic>>(
      '/api/documents/',
      queryParameters: {'id__in': (ids.toList()..sort()).join(','), 'fields': 'id,title', 'page_size': ids.length},
      cancelToken: cancelToken,
    );
    final page = Paginated.fromJson(r.data ?? const {}, Document.fromJson);
    return {for (final d in page.results) d.id: d.title};
  });

  Future<Document> document(int id) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/documents/$id/');
    return Document.fromJson(r.data ?? const {});
  });

  /// PATCH with only the changed fields. Allowed keys: title, correspondent, document_type, storage_path, tags,
  /// created (YYYY-MM-DD), archive_serial_number, custom_fields, content, owner.
  Future<Document> updateDocument(int id, Map<String, dynamic> changes) => _wrap(() async {
    final r = await _dio.patch<Map<String, dynamic>>('/api/documents/$id/', data: changes);
    return Document.fromJson(r.data ?? const {});
  });

  /// Moves the document to the trash (Paperless ≥ 2.10 keeps it there until emptied).
  Future<void> deleteDocument(int id) => _wrap(() async {
    await _dio.delete<void>('/api/documents/$id/');
  });

  Future<Uint8List> thumbnail(int id, {CancelToken? cancelToken}) => _bytes('/api/documents/$id/thumb/', cancelToken);

  /// Downloads the archived (OCR'd PDF) version, or the original when [original] is true, to [savePath].
  Future<String?> downloadDocument(
    int id,
    String savePath, {
    bool original = false,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) => _wrap(() async {
    final r = await _dio.download(
      '/api/documents/$id/download/',
      savePath,
      queryParameters: {if (original) 'original': true},
      onReceiveProgress: onProgress,
      cancelToken: cancelToken,
      options: Options(receiveTimeout: const Duration(minutes: 10)),
    );
    return _fileNameFrom(r.headers.value('content-disposition'));
  });

  Future<Uint8List> preview(int id, {CancelToken? cancelToken}) => _bytes('/api/documents/$id/preview/', cancelToken);

  Future<Map<String, dynamic>> metadata(int id) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/documents/$id/metadata/');
    return r.data ?? const {};
  });

  /// Suggested correspondents, types, tags, storage paths and dates for a document.
  Future<Map<String, dynamic>> suggestions(int id) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/documents/$id/suggestions/');
    return r.data ?? const {};
  });

  Future<List<Note>> notes(int id) => _wrap(() async {
    final r = await _dio.get<List<dynamic>>('/api/documents/$id/notes/');
    return (r.data ?? const []).whereType<Map<String, dynamic>>().map(Note.fromJson).toList();
  });

  Future<List<Note>> addNote(int id, String note) => _wrap(() async {
    final r = await _dio.post<List<dynamic>>('/api/documents/$id/notes/', data: {'note': note});
    return (r.data ?? const []).whereType<Map<String, dynamic>>().map(Note.fromJson).toList();
  });

  Future<List<Note>> deleteNote(int documentId, int noteId) => _wrap(() async {
    final r = await _dio.delete<List<dynamic>>('/api/documents/$documentId/notes/', queryParameters: {'id': noteId});
    return (r.data ?? const []).whereType<Map<String, dynamic>>().map(Note.fromJson).toList();
  });

  Future<int?> nextAsn() => _wrap(() async {
    final r = await _dio.get<dynamic>('/api/documents/next_asn/');
    final d = r.data;
    return d is int ? d : int.tryParse('$d');
  });

  Future<List<String>> autocomplete(String term, {int limit = 10}) => _wrap(() async {
    final r = await _dio.get<List<dynamic>>(
      '/api/search/autocomplete/',
      queryParameters: {'term': term, 'limit': limit},
    );
    return (r.data ?? const []).map((e) => e.toString()).toList();
  });

  /// `POST /api/documents/bulk_edit/` with a documented method, e.g. `add_tag`, `remove_tag`, `modify_tags`,
  /// `set_correspondent`, `set_document_type`, `set_storage_path`, `delete`, `reprocess`.
  /// Returns the queued task ID when supplied by the server.
  Future<String?> bulkEdit(List<int> documents, String method, Map<String, dynamic> parameters) => _wrap(() async {
    final r = await _dio.post<dynamic>(
      '/api/documents/bulk_edit/',
      data: {'documents': documents, 'method': method, 'parameters': parameters},
    );
    return r.data is Map ? r.data['task_id'] as String? : null;
  });

  // ---- PDF edit + reprocess -------------------------------------------------

  /// Rotates, deletes, reorders and splits the pages of one document's original PDF. API 10 has a dedicated
  /// endpoint; older servers use the `edit_pdf` bulk method, which exists since Paperless-ngx 2.18.0 (callers
  /// must hide the action on older servers). Returns the task ID, or null when the server does not report one.
  Future<String?> editPdf(
    int document,
    List<PdfPageOperation> operations, {
    bool updateDocument = false,
    bool deleteOriginal = false,
    bool includeMetadata = true,
  }) => _documentOperation('edit_pdf', [document], {
    'operations': [for (final o in operations) o.toJson()],
    'update_document': updateDocument,
    'delete_original': deleteOriginal,
    'include_metadata': includeMetadata,
  });

  /// Runs OCR and automatic matching again (replaces the archive file). Returns the task ID on API 10.
  Future<String?> reprocess(List<int> documents) => _documentOperation('reprocess', documents, const {});

  Future<String?> _documentOperation(String method, List<int> documents, Map<String, dynamic> parameters) =>
      _wrap(() async {
        final modern = apiVersion >= 10;
        final r = await _dio.post<dynamic>(
          modern ? '/api/documents/$method/' : '/api/documents/bulk_edit/',
          data: modern
              ? {'documents': documents, ...parameters}
              : {'documents': documents, 'method': method, 'parameters': parameters},
        );
        final data = r.data;
        final task = data is Map ? data['task_id'] : null;
        return task is String && task.isNotEmpty ? task : null;
      });

  /// BulkEditRequest for servers that omit the list of all matching document IDs.
  /// Keep the inbox filter fixed so an empty query can never target the entire archive.
  Future<String?> clearInboxTags(List<int> tags) => _wrap(() async {
    final r = await _dio.post<dynamic>(
      '/api/documents/bulk_edit/',
      data: {
        'all': true,
        'filters': {'is_in_inbox': 'true'},
        'method': 'modify_tags',
        'parameters': {'add_tags': <int>[], 'remove_tags': tags},
      },
    );
    return r.data is Map ? r.data['task_id'] as String? : null;
  });

  /// Uploads a file (`POST /api/documents/post_document/`). Returns the consumption task UUID.
  Future<String> uploadDocument({
    required List<int> bytes,
    required String fileName,
    String? title,
    DateTime? created,
    int? correspondent,
    int? documentType,
    int? storagePath,
    List<int> tags = const [],
    int? archiveSerialNumber,
    Map<int, Object?> customFields = const {},
    void Function(int sent, int total)? onProgress,
    CancelToken? cancelToken,
  }) => _wrap(() async {
    final form = FormData();
    form.files.add(MapEntry('document', MultipartFile.fromBytes(bytes, filename: fileName)));
    if (title != null && title.trim().isNotEmpty) form.fields.add(MapEntry('title', title.trim()));
    if (created != null) form.fields.add(MapEntry('created', '${ymd(created)}T00:00:00'));
    if (correspondent != null) form.fields.add(MapEntry('correspondent', '$correspondent'));
    if (documentType != null) form.fields.add(MapEntry('document_type', '$documentType'));
    if (storagePath != null) form.fields.add(MapEntry('storage_path', '$storagePath'));
    for (final t in tags) {
      form.fields.add(MapEntry('tags', '$t'));
    }
    if (archiveSerialNumber != null) form.fields.add(MapEntry('archive_serial_number', '$archiveSerialNumber'));
    if (customFields.isNotEmpty) {
      form.fields.add(
        MapEntry(
          'custom_fields',
          // post_document accepts an ID-to-value object, unlike document PATCH.
          jsonEncode({for (final e in customFields.entries) '${e.key}': e.value}),
        ),
      );
    }
    final r = await _dio.post<dynamic>(
      '/api/documents/post_document/',
      data: form,
      onSendProgress: onProgress,
      cancelToken: cancelToken,
      options: Options(receiveTimeout: const Duration(minutes: 5)),
    );
    final d = r.data;
    return d is String ? d : (d is Map ? '${d['task_id'] ?? d['id'] ?? ''}' : '$d');
  });

  // Offline sync needs a stable order and a trustworthy count before pruning.
  /// Fetch document metadata without transferring full OCR text on API v10.
  Future<Paginated<Document>> offlineMetadata({required int page, CancelToken? cancelToken}) => _wrap(() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/documents/',
      queryParameters: {
        'ordering': 'id',
        'page': page,
        'page_size': 100,
        if (apiVersion >= 10)
          'fields':
              'id,title,correspondent,document_type,storage_path,tags,created,created_date,modified,added,'
              'archive_serial_number,original_file_name,archived_file_name,owner,user_can_change,notes,'
              'custom_fields,page_count,mime_type',
      },
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data == null || data['count'] is! int || data['results'] is! List) {
      throw ApiException(ApiErrorKind.server);
    }
    final result = Paginated.fromJson(data, Document.fromJson);
    if (result.results.length != (data['results'] as List).length) throw ApiException(ApiErrorKind.server);
    return result;
  });

  // ---------------------------------------------------------------- merge

  // API 5 spans releases with different merge capabilities. Without X-Version,
  // wait for API 6 (2.14) before offering these operations.
  int get _api5Minor => int.tryParse(RegExp(r'^v?2[.](\d+)').firstMatch(serverVersion ?? '')?[1] ?? '') ?? 0;
  bool get supportsMerge => apiVersion >= 6 || (apiVersion == 5 && _api5Minor >= 7);
  bool get supportsDeleteOriginals => apiVersion >= 6 || (apiVersion == 5 && _api5Minor >= 10);

  /// Both merge implementations iterate [ids] in request order. Paperless 2.x
  /// accepts the same options inside bulk_edit.parameters and may omit the task ID.
  Future<String?> mergeDocuments(
    List<int> ids, {
    int? metadataDocumentId,
    bool deleteOriginals = false,
    bool archiveFallback = false,
  }) => _wrap(() async {
    if (!supportsMerge || (deleteOriginals && !supportsDeleteOriginals) || (archiveFallback && apiVersion < 7)) {
      throw ApiException(ApiErrorKind.unsupported);
    }
    if (ids.length < 2 ||
        ids.toSet().length != ids.length ||
        (metadataDocumentId != null && !ids.contains(metadataDocumentId))) {
      throw ApiException(ApiErrorKind.validation);
    }
    final options = {
      'metadata_document_id': metadataDocumentId,
      if (supportsDeleteOriginals) 'delete_originals': deleteOriginals,
      if (archiveFallback) 'archive_fallback': true,
    };
    final modern = apiVersion >= 10;
    final r = await _dio.post<Map<String, dynamic>>(
      modern ? '/api/documents/merge/' : '/api/documents/bulk_edit/',
      data: {
        'documents': ids,
        if (modern) ...options else ...{'method': 'merge', 'parameters': options},
      },
    );
    final id = r.data?['task_id'] as String?;
    if (id != null && id.isNotEmpty) return id;
    if (r.data?['result'] != 'OK') throw ApiException(ApiErrorKind.server, statusCode: r.statusCode);
    return null;
  });

  // ---------------------------------------------------------------- share links

  // Share links arrived with Paperless 2.0 (API 3, also used by late 1.x).
  bool get supportsShareLinks => apiVersion >= 3 && !RegExp(r'^v?1[.]').hasMatch(serverVersion ?? '');

  /// Public links are credentials. Keep them out of the offline response cache.
  Future<List<ShareLink>> shareLinks(int documentId) => _wrap(() async {
    final r = await _dio.get<List<dynamic>>('/api/documents/$documentId/share_links/');
    final links = <ShareLink>[];
    for (final json in r.data!.cast<Map<String, dynamic>>()) {
      var link = ShareLink.fromJson(json);
      // Early 2.x document responses omit file_version. A user may be
      // allowed to list links without having access to the individual record.
      if (link.fileVersion == null && apiVersion < 10) {
        try {
          final detail = await _dio.get<Map<String, dynamic>>('/api/share_links/${link.id}/');
          link = ShareLink.fromJson(detail.data!);
        } on DioException catch (e) {
          if (![403, 404].contains(e.response?.statusCode)) rethrow;
        }
      }
      links.add(link);
    }
    return links;
  });

  /// Creates a public file link. A null expiration means unlimited lifetime.
  Future<ShareLink> createShareLink(
    int documentId, {
    required DateTime? expiration,
    required ShareFileVersion fileVersion,
  }) => _wrap(() async {
    final r = await _dio.post<Map<String, dynamic>>(
      '/api/share_links/',
      data: {
        'document': documentId,
        'expiration': expiration?.toUtc().toIso8601String(),
        'file_version': fileVersion.name,
      },
    );
    return ShareLink.fromJson(r.data!);
  });

  /// Revokes access through this link only.
  Future<void> deleteShareLink(int id) => _wrap(() async {
    await _dio.delete<void>('/api/share_links/$id/');
  });

  // ---------------------------------------------------------------- tasks

  /// Latest tasks or a single consumption task. A server may retain years of history.
  Future<List<PaperlessTask>> tasks({String? taskId, bool? acknowledged}) async =>
      (await taskPage(taskId: taskId, acknowledged: acknowledged)).results;

  /// Load a bounded page, retaining the server's count and next-page indicator.
  Future<Paginated<PaperlessTask>> taskPage({
    String? taskId,
    bool? acknowledged,
    List<TaskStatus> statuses = const [],
    int page = 1,
    int? pageSize,
  }) => _wrap(() async {
    final response = await _dio.get<dynamic>(
      '/api/tasks/',
      queryParameters: {
        'task_id': ?taskId,
        'acknowledged': ?acknowledged,
        if (apiVersion >= 10 && statuses.isNotEmpty) 'status': statuses.map((s) => s.name).toList(),
        if (page > 1) 'page': page,
        'page_size': ?pageSize,
      },
    );
    final data = response.data;
    if (data is List) {
      final results = data.whereType<Map<String, dynamic>>().map(PaperlessTask.fromJson).toList();
      return Paginated(count: results.length, results: results);
    }
    return Paginated.fromJson(data as Map<String, dynamic>, PaperlessTask.fromJson);
  });

  Future<void> acknowledgeTasks(List<int> ids) => _wrap(() async {
    await _dio.post<dynamic>('/api/tasks/acknowledge/', data: {'tasks': ids});
  });

  // ---------------------------------------------------------------- labels

  /// Loads every object of a kind (follows pagination).
  Future<List<Label>> labels(LabelKind kind) => _wrap(() async {
    final all = <Label>[];
    var page = 1;
    while (true) {
      final r = await _dio.get<Map<String, dynamic>>(
        '/api/${kind.endpoint}/',
        queryParameters: {'page': page, 'page_size': 100, 'ordering': 'name'},
      );
      final p = Paginated.fromJson(r.data ?? const {}, (j) => Label.fromJson(kind, j));
      all.addAll(p.results);
      if (!p.hasMore || p.results.isEmpty) break;
      page++;
    }
    return all;
  });

  Future<Label> createLabel(Label label) => _wrap(() async {
    final r = await _dio.post<Map<String, dynamic>>('/api/${label.kind.endpoint}/', data: label.toWriteJson());
    return Label.fromJson(label.kind, r.data ?? const {});
  });

  Future<Label> updateLabel(Label label) => _wrap(() async {
    final r = await _dio.patch<Map<String, dynamic>>(
      '/api/${label.kind.endpoint}/${label.id}/',
      data: label.toWriteJson(),
    );
    return Label.fromJson(label.kind, r.data ?? const {});
  });

  Future<void> deleteLabel(LabelKind kind, int id) => _wrap(() async {
    await _dio.delete<void>('/api/${kind.endpoint}/$id/');
  });

  /// `POST /api/storage_paths/test/` — resolves a storage-path template against a document.
  Future<String> testStoragePath(String pathTemplate, int documentId) => _wrap(() async {
    final r = await _dio.post<dynamic>(
      '/api/storage_paths/test/',
      data: {'path': pathTemplate, 'document': documentId},
    );
    return r.data as String? ?? '';
  });

  // ---------------------------------------------------------------- custom fields

  Future<List<CustomField>> customFields() => _wrap(() async {
    final all = <CustomField>[];
    var page = 1;
    while (true) {
      final r = await _dio.get<Map<String, dynamic>>(
        '/api/custom_fields/',
        queryParameters: {'page': page, 'page_size': 100},
      );
      final p = Paginated.fromJson(r.data ?? const {}, CustomField.fromJson);
      all.addAll(p.results);
      if (!p.hasMore || p.results.isEmpty) break;
      page++;
    }
    all.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return all;
  });

  Future<CustomField> createCustomField(String name, CustomFieldType type, {Map<String, dynamic>? extraData}) =>
      _wrap(() async {
        final r = await _dio.post<Map<String, dynamic>>(
          '/api/custom_fields/',
          data: {'name': name, 'data_type': type.name, 'extra_data': ?extraData},
        );
        return CustomField.fromJson(r.data ?? const {});
      });

  Future<CustomField> updateCustomField(int id, {String? name, Map<String, dynamic>? extraData}) => _wrap(() async {
    final r = await _dio.patch<Map<String, dynamic>>(
      '/api/custom_fields/$id/',
      data: {'name': ?name, 'extra_data': ?extraData},
    );
    return CustomField.fromJson(r.data ?? const {});
  });

  Future<void> deleteCustomField(int id) => _wrap(() async {
    await _dio.delete<void>('/api/custom_fields/$id/');
  });

  // ---------------------------------------------------------------- saved views

  Future<List<SavedView>> savedViews() => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/saved_views/', queryParameters: {'page_size': 100});
    return Paginated.fromJson(r.data ?? const {}, SavedView.fromJson).results;
  });

  /// Document count of a saved view, computed with the same filter the list uses.
  Future<int> countDocuments(DocumentQuery query) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/api/documents/',
      queryParameters: {
        ...query.toQueryParameters(apiVersion: apiVersion),
        'page_size': 1,
        'fields': 'id',
      },
    );
    return (r.data?['count'] as num?)?.toInt() ?? 0;
  });

  /// Whether document [id] matches [query] (documents provider: is it inside this folder?).
  Future<bool> documentMatches(DocumentQuery query, int id) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/api/documents/',
      queryParameters: {
        ...query.toQueryParameters(apiVersion: apiVersion),
        'id__in': '$id',
        'page_size': 1,
        'fields': 'id',
      },
    );
    return Paginated.fromJson(r.data ?? const {}, Document.fromJson).results.any((d) => d.id == id);
  });

  /// Every document id matching [query] (offline views), paged by 100. Uses the `all` id list when a server sends
  /// it (Paperless 3.6 does not). Throws if the listing is incomplete, so callers never prune against it.
  Future<Set<int>> documentIds(DocumentQuery query, {CancelToken? cancelToken}) => _wrap(() async {
    final params = {...query.toQueryParameters(apiVersion: apiVersion), 'fields': 'id'};
    final ids = <int>{};
    int? count;
    for (var page = 1; ; page++) {
      final r = await _dio.get<Map<String, dynamic>>(
        '/api/documents/',
        queryParameters: {...params, 'page': page, 'page_size': 100},
        cancelToken: cancelToken,
      );
      final data = r.data;
      if (data == null || data['count'] is! int || data['results'] is! List) throw ApiException(ApiErrorKind.server);
      final result = Paginated.fromJson(data, Document.fromJson);
      if (count != null && result.count != count) throw ApiException(ApiErrorKind.server);
      count = result.count;
      if (page == 1 && result.all.length == count) return result.all.toSet();
      ids.addAll(result.results.map((d) => d.id));
      if (!result.hasMore) break;
      if (result.results.isEmpty) throw ApiException(ApiErrorKind.server);
    }
    if (ids.length != count) throw ApiException(ApiErrorKind.server);
    return ids;
  });

  // ---------------------------------------------------------------- trash

  Future<Paginated<Document>> trash({int page = 1}) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/trash/', queryParameters: {'page': page, 'page_size': 50});
    return Paginated.fromJson(r.data ?? const {}, Document.fromJson);
  });

  /// `action`: `restore` or `empty`. Empty [documents] with `empty` empties the whole trash.
  Future<void> trashAction(String action, {List<int> documents = const []}) => _wrap(() async {
    await _dio.post<dynamic>('/api/trash/', data: {'action': action, if (documents.isNotEmpty) 'documents': documents});
  });

  // ---------------------------------------------------------------- workflows (hosted push)

  /// Current API version of the server (`X-Api-Version`), which may be newer than the one negotiated at login.
  Future<int> serverApiVersion() => _wrap(() async {
    final r = await _dio.get<dynamic>('/api/documents/', queryParameters: {'page_size': 1, 'fields': 'id'});
    return int.tryParse(r.headers.value('x-api-version') ?? '') ?? apiVersion;
  });

  /// Username and permission codenames (e.g. `add_workflow`) from `/api/ui_settings/`.
  Future<({String username, Set<String>? permissions})> userPermissions() => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/ui_settings/');
    final user = r.data?['user'];
    final permissions = r.data?['permissions'];
    return (
      username: user is Map ? user['username'] as String? ?? '' : '',
      permissions: permissions is List ? permissions.whereType<String>().toSet() : null,
    );
  });

  /// All workflows as raw JSON: updates must send back nested triggers/actions unchanged.
  Future<List<Map<String, dynamic>>> workflows() => _wrap(() async {
    final all = <Map<String, dynamic>>[];
    for (var page = 1; ; page++) {
      final r = await _dio.get<Map<String, dynamic>>(
        '/api/workflows/',
        queryParameters: {'page': page, 'page_size': 100},
      );
      all.addAll((r.data?['results'] as List).cast<Map<String, dynamic>>());
      if (r.data?['next'] == null) return all;
    }
  });

  Future<void> createWorkflow(Map<String, dynamic> body) => _wrap(() async {
    await _dio.post<dynamic>('/api/workflows/', data: body);
  });

  Future<void> updateWorkflow(int id, Map<String, dynamic> changes) => _wrap(() async {
    await _dio.patch<dynamic>('/api/workflows/$id/', data: changes);
  });

  Future<void> deleteWorkflow(int id) => _wrap(() async {
    await _dio.delete<void>('/api/workflows/$id/');
  });

  // ---------------------------------------------------------------- notification + reminder lookups

  /// Title and correspondent of one document for a notification; null when it is not visible to the user.
  Future<Document?> documentSummary(int id) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>(
      '/api/documents/',
      queryParameters: {'id__in': '$id', 'fields': 'id,title,correspondent', 'page_size': 1},
    );
    return Paginated.fromJson(r.data ?? const {}, Document.fromJson).results.firstOrNull;
  });

  Future<String?> correspondentName(int id) => _wrap(() async {
    final r = await _dio.get<Map<String, dynamic>>('/api/correspondents/$id/');
    return r.data?['name'] as String?;
  });

  /// Every document matching [filter] (documented `/api/documents/` parameters) with the fields reminders need.
  Future<List<Document>> reminderDocuments(Map<String, dynamic> filter) => _wrap(() async {
    final all = <Document>[];
    for (var page = 1; ; page++) {
      final r = await _dio.get<Map<String, dynamic>>(
        '/api/documents/',
        queryParameters: {
          ...filter,
          'fields': 'id,tags,correspondent,document_type,custom_fields,added',
          'ordering': 'id',
          'page': page,
          'page_size': 100,
        },
      );
      final result = Paginated.fromJson(r.data ?? const {}, Document.fromJson);
      all.addAll(result.results);
      if (!result.hasMore || result.results.isEmpty) return all;
    }
  });

  // ---------------------------------------------------------------- helpers

  Future<Uint8List> _bytes(String path, CancelToken? cancelToken) => _wrap(() async {
    final r = await _dio.get<List<int>>(
      path,
      options: Options(responseType: ResponseType.bytes),
      cancelToken: cancelToken,
    );
    return Uint8List.fromList(r.data ?? const []);
  });

  static String? _fileNameFrom(String? disposition) {
    if (disposition == null) return null;
    final star = RegExp(r"filename\*=(?:UTF-8'')?([^;]+)", caseSensitive: false).firstMatch(disposition);
    if (star != null) return Uri.decodeComponent(star.group(1)!.trim().replaceAll('"', ''));
    final plain = RegExp(r'filename="?([^";]+)"?', caseSensitive: false).firstMatch(disposition);
    return plain?.group(1)?.trim();
  }

  void close() => _dio.close();
}
