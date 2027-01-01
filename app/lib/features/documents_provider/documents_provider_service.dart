import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import '../../core/accounts/account_store.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/api/server_account.dart';
import '../../core/storage/app_settings.dart';
import '../../core/storage/cache_db.dart';
import '../pick/picked_files.dart';
import '../sync/offline_storage.dart' show offlineKey;
import 'provider_ids.dart';

/// Short, stable error codes for `PaperdeckDocumentsProvider.kt`. They carry no server text and no document data.
enum ProviderError { notFound, offline, auth, failed }

class ProviderException implements Exception {
  const ProviderException(this.error);
  final ProviderError error;

  factory ProviderException.from(ApiException e) => ProviderException(switch (e.kind) {
    ApiErrorKind.network => ProviderError.offline,
    ApiErrorKind.unauthorized || ApiErrorKind.forbidden => ProviderError.auth,
    ApiErrorKind.notFound => ProviderError.notFound,
    _ => ProviderError.failed,
  });

  @override
  String toString() => 'ProviderException(${error.name})';
}

typedef ProviderRow = Map<String, Object?>;

/// The documents Paperdeck offers in Android's file picker (Storage Access Framework), read-only. Answers the calls of
/// `PaperdeckDocumentsProvider.kt` with plain maps.
///
/// Every call checks [_account] first: with the app lock on or the setting off there is nothing to see, also for apps
/// that still hold a permission for a document from before.
class DocumentsProviderService {
  DocumentsProviderService({
    required this.store,
    required this.clientFor,
    required this.settings,
    required this.database,
    required this.cache,
    this.now = DateTime.now,
  });

  final AccountStore store;
  final Future<PaperlessClient?> Function(ServerAccount) clientFor;

  /// Reads the stored settings afresh: the app changes them in another Flutter engine.
  final Future<AppSettings> Function() settings;

  /// The app's cache database, null when there is none (yet). Only read here.
  final Future<CacheDb?> Function() database;

  /// The app's cache directory.
  final Future<Directory> Function() cache;
  final DateTime Function() now;

  /// "Recently added" and Android's "Recent" list.
  static const recentLimit = 50;

  /// Other folders list only their newest documents (one request). The picker has no paging; older ones are found
  /// with the search.
  static const folderLimit = 100;
  static const searchLimit = 50;

  /// Root, folder and id prefix of the scans kept on this device ([recentScans]). They are no Paperless documents
  /// (yet) and belong to no account, so their ids are `scans/<directory>/<file name>`.
  static const scansId = 'scans';
  static const scansLimit = 20;

  static const _fileLifetime = Duration(days: 1);
  static const _memoLifetime = Duration(minutes: 5);
  static const _memoSize = 500;

  /// Kept between calls, because the picker asks for the thumbnails of a whole folder at once. Replaced when the
  /// account or its credentials change.
  final _clients = <String, ({String fingerprint, Future<PaperlessClient?> client})>{};

  /// Documents of the last listings: Android asks for each of them again when it is opened.
  final _documents = <String, ({DateTime at, Document document})>{};

  /// Which documents a folder listed, see [isChild].
  final _members = <String, ({DateTime at, Set<int> ids})>{};
  DateTime? _cleaned;
  int _downloads = 0;

  // ------------------------------------------------------------ access

  Future<List<ServerAccount>> _accounts() async {
    final current = await settings();
    // Android's picker cannot show Paperdeck's unlock prompt, so showing documents there would bypass the lock.
    if (current.biometricLock || !current.showInFilePicker) return const [];
    final result = <ServerAccount>[];
    for (final account in await store.accounts()) {
      if ((await store.secrets(account.id))?.token.isNotEmpty ?? false) result.add(account);
    }
    return result;
  }

  Future<ServerAccount> _account(String id) async =>
      (await _accounts()).where((a) => a.id == id).firstOrNull ??
      (throw const ProviderException(ProviderError.notFound));

  Future<(ServerAccount, ProviderId)> _resolve(String raw) async {
    final id = ProviderId.parse(raw);
    if (id == null) throw const ProviderException(ProviderError.notFound);
    return (await _account(id.accountId), id);
  }

  Future<PaperlessClient> _client(ServerAccount account) async {
    final secrets = await store.secrets(account.id);
    final fingerprint = '${account.toJson()}${secrets?.toJson()}';
    var entry = _clients[account.id];
    if (entry == null || entry.fingerprint != fingerprint) {
      final previous = entry?.client;
      // Stored before it is ready, so that simultaneous calls share one client.
      entry = _clients[account.id] = (fingerprint: fingerprint, client: clientFor(account));
      if (previous != null) unawaited(previous.then((client) => client?.close(), onError: (_) {}));
    }
    PaperlessClient? client;
    try {
      client = await entry.client;
    } finally {
      // Try again next time instead of remembering the failure.
      if (client == null && identical(_clients[account.id]?.client, entry.client)) _clients.remove(account.id);
    }
    return client ?? (throw const ProviderException(ProviderError.auth));
  }

  /// Runs [action], turning API errors into [ProviderException]s.
  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on ApiException catch (e) {
      throw ProviderException.from(e);
    }
  }

  /// A listing that fails on the server is an empty folder with an error code the picker shows as a message.
  Future<Map<String, Object?>> _listing(Future<List<ProviderRow>> Function() load) async {
    try {
      return {'rows': await _guard(load), 'error': null};
    } on ProviderException catch (e) {
      return {'rows': const <ProviderRow>[], 'error': e.error.name};
    }
  }

  // ------------------------------------------------------------ tree

  /// One root per signed-in account; `summary` tells several accounts apart.
  Future<List<ProviderRow>> roots() async {
    final accounts = await _accounts();
    return [
      for (final account in accounts)
        {
          'id': account.id,
          'documentId': '${ProviderId(account.id, ProviderNode.root)}',
          'summary': accounts.length > 1 ? account.label : null,
        },
      // Android's "Recent" screen only asks roots that are `local`; the accounts are not, they need the server.
      // Also without scans: that screen asks only the roots known when it opens, so a root that appears with the first
      // scan would come too late for it.
      if (accounts.isNotEmpty) {'id': scansId, 'documentId': scansId, 'summary': null, 'local': true},
    ];
  }

  Future<List<RecentScan>> _scans() async {
    if ((await _accounts()).isEmpty) throw const ProviderException(ProviderError.notFound);
    return recentScans(await cache(), now: now(), limit: scansLimit);
  }

  static String _scanId(RecentScan scan) =>
      '$scansId/${p.basename(p.dirname(scan.file.path))}/${p.basename(scan.file.path)}';

  static bool _isScan(String rawId) => rawId.startsWith('$scansId/');

  /// Only compares ids with the scans that exist, so an id from another app never becomes a path.
  Future<RecentScan> _scan(String rawId) async =>
      (await _scans()).where((scan) => _scanId(scan) == rawId).firstOrNull ??
      (throw const ProviderException(ProviderError.notFound));

  static ProviderRow _scanRow(RecentScan scan) => {
    'id': _scanId(scan),
    'node': ProviderNode.doc.name,
    'name': scan.file.name,
    'mimeType': scan.file.mimeType,
    'size': scan.size,
    'modified': scan.modified.millisecondsSinceEpoch,
    'thumbnail': scan.file.mimeType.startsWith('image/'),
  };

  Future<Map<String, Object?>> children(String rawId) async {
    if (rawId == scansId) return {'rows': (await _scans()).map(_scanRow).toList(), 'error': null};
    final (account, id) = await _resolve(rawId);
    return switch (id.node) {
      ProviderNode.root => _listing(() => _topFolders(account)),
      ProviderNode.recent => recent(account.id),
      ProviderNode.offline => _listing(() => _offlineRows(account)),
      ProviderNode.tags => _labelFolders(account, LabelKind.tag, ProviderNode.tag),
      ProviderNode.correspondents => _labelFolders(account, LabelKind.correspondent, ProviderNode.correspondent),
      ProviderNode.types => _labelFolders(account, LabelKind.documentType, ProviderNode.type),
      ProviderNode.views => _listing(() async {
        final views = await _views(account);
        return [for (final v in _byName(views, (v) => v.name)) _folder(account, ProviderNode.view, v.id, v.name)];
      }),
      ProviderNode.doc => throw const ProviderException(ProviderError.notFound),
      _ => _listing(() async => _query(account, await _folderQuery(account, id), folderLimit, folder: id)),
    };
  }

  /// [rootId] is the account id.
  Future<Map<String, Object?>> recent(String rootId) async {
    if (rootId == scansId) return children(scansId);
    final account = await _account(rootId);
    return _listing(() => _query(account, _newest, recentLimit, folder: ProviderId(account.id, ProviderNode.recent)));
  }

  /// Paperless' full-text search, as in the app.
  Future<Map<String, Object?>> search(String rootId, String text) async {
    final account = await _account(rootId);
    if (text.trim().isEmpty) return {'rows': const <ProviderRow>[], 'error': null};
    return _listing(
      () => _query(account, DocumentQuery(text: text, fullText: true, sortField: SortField.score), searchLimit),
    );
  }

  /// A single row. Android also asks for it after a document was picked (name and size for the receiving app).
  Future<ProviderRow> document(String rawId) async {
    if (rawId == scansId) {
      await _scans(); // Checks the access.
      return const {'id': scansId, 'node': scansId, 'name': null, 'byDate': true};
    }
    if (_isScan(rawId)) return _scanRow(await _scan(rawId));
    final (account, id) = await _resolve(rawId);
    return _guard(() async {
      switch (id.node) {
        case ProviderNode.doc:
          final copy = await _offlineCopy(account, id.item!);
          return _documentRow(account, await _document(account, id.item!), copy?.size);
        case ProviderNode.tag || ProviderNode.correspondent || ProviderNode.type:
          final labels = await _labels(account, _labelKind(id.node), preferStored: true);
          final label = labels.where((l) => l.id == id.item).firstOrNull;
          if (label == null) throw const ProviderException(ProviderError.notFound);
          return _folder(account, id.node, id.item, label.name);
        case ProviderNode.view:
          return _folder(account, id.node, id.item, (await _view(account, id.item!)).name);
        default:
          return _folder(account, id.node);
      }
    });
  }

  /// Whether [child] is anywhere below [parent]. Android asks before every access through a permission for a whole
  /// folder, so this must not say yes to a document that is not in that folder.
  Future<bool> isChild(String parent, String child) async {
    if (parent == scansId) {
      try {
        return _isScan(child) && _scanId(await _scan(child)) == child;
      } on ProviderException {
        return false;
      }
    }
    final outer = ProviderId.parse(parent);
    final inner = ProviderId.parse(child);
    if (outer == null || inner == null) return false;
    final account = (await _accounts()).where((a) => a.id == outer.accountId).firstOrNull;
    if (account == null) return false;
    if (inner.accountId != outer.accountId || inner.node == ProviderNode.root) return false;
    if (outer.node == ProviderNode.root) return true;
    if (inner.node != ProviderNode.doc) {
      return switch (outer.node) {
        ProviderNode.tags => inner.node == ProviderNode.tag,
        ProviderNode.correspondents => inner.node == ProviderNode.correspondent,
        ProviderNode.types => inner.node == ProviderNode.type,
        ProviderNode.views => inner.node == ProviderNode.view,
        _ => false,
      };
    }
    try {
      return await _contains(account, outer, inner.item!);
    } on ApiException {
      return false;
    } on ProviderException {
      return false;
    }
  }

  Future<bool> _contains(ServerAccount account, ProviderId folder, int docId) async {
    final known = _members['$folder'];
    if (known != null && _isFresh(known.at) && known.ids.contains(docId)) return true;
    switch (folder.node) {
      case ProviderNode.doc:
        return false;
      case ProviderNode.offline:
        return await _offlineCopy(account, docId) != null;
      case ProviderNode.recent:
        await _query(account, _newest, recentLimit, folder: folder);
        return _members['$folder']!.ids.contains(docId);
      case ProviderNode.tags:
        return (await _document(account, docId)).tags.isNotEmpty;
      case ProviderNode.correspondents:
        return (await _document(account, docId)).correspondent != null;
      case ProviderNode.types:
        return (await _document(account, docId)).documentType != null;
      case ProviderNode.views:
        for (final view in await _views(account)) {
          if (await _contains(account, ProviderId(account.id, ProviderNode.view, view.id), docId)) return true;
        }
        return false;
      default:
        final client = await _client(account);
        return client.documentMatches(await _folderQuery(account, folder), docId);
    }
  }

  // ------------------------------------------------------------ files

  /// The file behind a document: its offline copy, else the archived PDF (or the original if there is none),
  /// downloaded to `cache/provider/`.
  Future<String> open(String rawId, {CancelToken? cancel}) async {
    if (_isScan(rawId)) return (await _scan(rawId)).file.path;
    final (account, id) = await _resolve(rawId);
    if (id.node != ProviderNode.doc) throw const ProviderException(ProviderError.notFound);
    final copy = await _offlineCopy(account, id.item!);
    if (copy != null) return copy.path;
    return _guard(() async {
      final client = await _client(account);
      final doc = await _document(account, id.item!);
      return _cached(
        account,
        '${doc.id}-${_version(doc)}.${pickedExtension(_mimeType(doc), doc.originalFileName)}',
        (path) => client.downloadDocument(doc.id, path, cancelToken: cancel),
      );
    });
  }

  Future<String> thumbnail(String rawId, {CancelToken? cancel}) async {
    if (_isScan(rawId)) {
      final file = (await _scan(rawId)).file;
      return file.mimeType.startsWith('image/') ? file.path : throw const ProviderException(ProviderError.notFound);
    }
    final (account, id) = await _resolve(rawId);
    if (id.node != ProviderNode.doc) throw const ProviderException(ProviderError.notFound);
    return _guard(() async {
      final client = await _client(account);
      final doc = await _document(account, id.item!);
      return _cached(
        account,
        '${doc.id}-${_version(doc)}.thumb',
        (path) async => File(path).writeAsBytes(await client.thumbnail(doc.id, cancelToken: cancel)),
      );
    });
  }

  /// [name] in the account's provider cache, produced by [write] unless it is there already.
  Future<String> _cached(ServerAccount account, String name, Future<Object?> Function(String path) write) async {
    final root = await cache();
    await _clean(root);
    final directory = await providerCacheDirectory(root, account.id).create(recursive: true);
    final file = File(p.join(directory.path, name));
    if (await file.exists()) {
      await file.setLastModified(now()); // In use: keep it for another day.
      return file.path;
    }
    // Two apps may ask for the same document at once: each download has its own file until it is complete.
    final partial = File('${file.path}.${_downloads++}.part');
    try {
      await write(partial.path);
      if (await partial.length() == 0) throw const ProviderException(ProviderError.failed);
      await partial.rename(file.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
    return file.path;
  }

  /// Removes files that were not used for a day; looks at most once an hour.
  Future<void> _clean(Directory root) async {
    final time = now();
    if (_cleaned != null && time.difference(_cleaned!) < const Duration(hours: 1)) return;
    _cleaned = time;
    final directory = Directory(p.join(root.path, 'provider'));
    if (!await directory.exists()) return;
    final cutoff = time.subtract(_fileLifetime);
    await for (final entry in directory.list(recursive: true, followLinks: false)) {
      if (entry is! File) continue;
      try {
        if ((await entry.lastModified()).isBefore(cutoff)) await entry.delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  static String _version(Document doc) => '${(doc.modified ?? doc.added)?.millisecondsSinceEpoch ?? 0}';

  // ------------------------------------------------------------ rows

  /// Folder names come from the server for labels and views; the fixed folders are named by Android's string
  /// resources (`name` null). `byDate`: the picker should sort by date instead of by name.
  ProviderRow _folder(ServerAccount account, ProviderNode node, [int? item, String? name]) => {
    'id': '${ProviderId(account.id, node, item)}',
    'node': node.name,
    'name': name,
    'byDate': switch (node) {
      ProviderNode.recent ||
      ProviderNode.inbox ||
      ProviderNode.offline ||
      ProviderNode.tag ||
      ProviderNode.correspondent ||
      ProviderNode.type => true,
      _ => false,
    },
  };

  /// [size] is only known for files on this device: Paperless does not list it.
  ProviderRow _documentRow(ServerAccount account, Document doc, int? size) => {
    'id': '${ProviderId(account.id, ProviderNode.doc, doc.id)}',
    'node': ProviderNode.doc.name,
    'name': pickedFileName(doc.title, pickedExtension(_mimeType(doc), doc.originalFileName)),
    'mimeType': _mimeType(doc),
    'size': size,
    'modified': (doc.modified ?? doc.added)?.millisecondsSinceEpoch,
  };

  /// What [open] delivers: the archived version is always a PDF.
  static String _mimeType(Document doc) => doc.isPdf
      ? 'application/pdf'
      : doc.mimeType ?? lookupMimeType(doc.originalFileName ?? '') ?? 'application/octet-stream';

  Future<List<ProviderRow>> _topFolders(ServerAccount account) async {
    var hasInbox = false;
    try {
      // The stored tags are good enough here and keep the first screen instant, also without a connection.
      hasInbox = (await _labels(account, LabelKind.tag, preferStored: true)).any((t) => t.isInboxTag);
    } on ApiException {
      // Unknown: leave the inbox out, everything else still works.
    }
    return [
      for (final node in [
        ProviderNode.recent,
        if (hasInbox) ProviderNode.inbox,
        ProviderNode.offline,
        ProviderNode.tags,
        ProviderNode.correspondents,
        ProviderNode.types,
        ProviderNode.views,
      ])
        _folder(account, node),
    ];
  }

  Future<Map<String, Object?>> _labelFolders(ServerAccount account, LabelKind kind, ProviderNode node) =>
      _listing(() async {
        final labels = await _labels(account, kind);
        return [for (final l in _byName(labels, (l) => l.name)) _folder(account, node, l.id, l.name)];
      });

  static List<T> _byName<T>(List<T> items, String Function(T) name) =>
      [...items]..sort((a, b) => name(a).toLowerCase().compareTo(name(b).toLowerCase()));

  Future<List<ProviderRow>> _query(ServerAccount account, DocumentQuery query, int limit, {ProviderId? folder}) async {
    final client = await _client(account);
    final page = await client.documents(query, pageSize: limit, summaryOnly: true);
    if (folder != null) _members['$folder'] = (at: now(), ids: {for (final doc in page.results) doc.id});
    final copies = {for (final copy in await _offlineCopies(account)) copy.docId: copy.size};
    for (final doc in page.results) {
      _remember(account, doc);
    }
    return [for (final doc in page.results) _documentRow(account, doc, copies[doc.id])];
  }

  /// Every offline copy, newest first. Needs no network, and has no limit: without a connection nothing else would
  /// find the rest.
  Future<List<ProviderRow>> _offlineRows(ServerAccount account) async {
    final copies = await _offlineCopies(account);
    if (copies.isEmpty) return const [];
    final stored = await (await database())!.getPrefix(account.id, 'offline.');
    final entries = <({OfflineDoc copy, Document doc})>[];
    for (final copy in copies) {
      if (await File(copy.path).exists()) {
        entries.add((copy: copy, doc: _offlineDocument(copy, stored[offlineKey(copy.docId)])));
      }
    }
    DateTime date(Document doc) => doc.added ?? doc.modified ?? DateTime(0);
    entries.sort((a, b) => date(b.doc).compareTo(date(a.doc)));
    return [for (final e in entries) _documentRow(account, e.doc, e.copy.size)];
  }

  // ------------------------------------------------------------ data

  static const _newest = DocumentQuery(sortField: SortField.added);

  Future<DocumentQuery> _folderQuery(ServerAccount account, ProviderId id) async => switch (id.node) {
    ProviderNode.inbox => const DocumentQuery(inInbox: true, sortField: SortField.added),
    ProviderNode.tag => DocumentQuery(tagIds: {id.item!}, sortField: SortField.added),
    ProviderNode.correspondent => DocumentQuery(correspondentIds: {id.item!}, sortField: SortField.added),
    ProviderNode.type => DocumentQuery(documentTypeIds: {id.item!}, sortField: SortField.added),
    ProviderNode.view => DocumentQuery.fromSavedView(await _view(account, id.item!)),
    _ => throw const ProviderException(ProviderError.notFound),
  };

  static LabelKind _labelKind(ProviderNode node) => switch (node) {
    ProviderNode.tag => LabelKind.tag,
    ProviderNode.correspondent => LabelKind.correspondent,
    _ => LabelKind.documentType,
  };

  /// From the server; the copy the app stored (`labelsProvider`) when there is no connection or [preferStored].
  Future<List<Label>> _labels(ServerAccount account, LabelKind kind, {bool preferStored = false}) async => _stored(
    account,
    'labels.${kind.endpoint}',
    (json) => Label.fromJson(kind, json),
    (client) => client.labels(kind),
    preferStored: preferStored,
  );

  Future<List<SavedView>> _views(ServerAccount account, {bool preferStored = false}) =>
      _stored(account, 'saved_views', SavedView.fromJson, (client) => client.savedViews(), preferStored: preferStored);

  /// The stored copy may predate a new view.
  Future<SavedView> _view(ServerAccount account, int id) async =>
      (await _views(account, preferStored: true)).where((v) => v.id == id).firstOrNull ??
      (await _views(account)).where((v) => v.id == id).firstOrNull ??
      (throw const ProviderException(ProviderError.notFound));

  Future<List<T>> _stored<T>(
    ServerAccount account,
    String key,
    T Function(Map<String, dynamic>) decode,
    Future<List<T>> Function(PaperlessClient) fetch, {
    required bool preferStored,
  }) async {
    Future<List<T>?> stored() async {
      final value = (await (await database())?.get(account.id, key))?.value;
      return value is List ? value.whereType<Map<String, dynamic>>().map(decode).toList() : null;
    }

    if (preferStored) {
      final list = await stored();
      if (list != null) return list;
    }
    try {
      return await fetch(await _client(account));
    } on ApiException catch (e) {
      final list = e.isOfflineError ? await stored() : null;
      if (list == null) rethrow;
      return list;
    }
  }

  Future<Document> _document(ServerAccount account, int id) async {
    final known = _documents['${account.id}/$id'];
    if (known != null && _isFresh(known.at)) return known.document;
    final copy = await _offlineCopy(account, id);
    if (copy != null) {
      return _offlineDocument(copy, (await (await database())?.get(account.id, offlineKey(id)))?.value);
    }
    final doc = await (await _client(account)).document(id);
    _remember(account, doc);
    return doc;
  }

  void _remember(ServerAccount account, Document doc) {
    final key = '${account.id}/${doc.id}';
    _documents.remove(key); // Re-inserted at the end: the first entry is the oldest.
    if (_documents.length >= _memoSize) _documents.remove(_documents.keys.first);
    _documents[key] = (at: now(), document: doc);
  }

  bool _isFresh(DateTime at) => now().difference(at) < _memoLifetime;

  /// Older copies may have no stored metadata.
  static Document _offlineDocument(OfflineDoc copy, Object? json) => json is Map<String, dynamic>
      ? Document.fromJson(json)
      : Document(
          id: copy.docId,
          title: p.basenameWithoutExtension(copy.path),
          originalFileName: p.basename(copy.path),
          mimeType: lookupMimeType(copy.path),
          modified: DateTime.tryParse(copy.modified ?? ''),
        );

  Future<List<OfflineDoc>> _offlineCopies(ServerAccount account) async =>
      await (await database())?.offlineDocs(account.id) ?? const [];

  Future<OfflineDoc?> _offlineCopy(ServerAccount account, int id) async {
    final copy = await (await database())?.offline(account.id, id);
    if (copy == null) return null;
    final file = File(copy.path);
    return await file.exists() && await file.length() > 0 ? copy : null;
  }
}
