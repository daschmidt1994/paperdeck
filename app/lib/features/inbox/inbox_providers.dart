import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/accounts/session.dart';

/// Documents in inbox, paginated. Sorted by added desc.
final inboxProvider = FutureProvider.family<Cached<List<Document>>, int>((ref, page) {
  final client = ref.watch(clientProvider);
  final stats = ref.watch(statisticsProvider);
  final inboxTags = switch (stats) {
    AsyncData(:final value) => value.data.inboxTags,
    _ => const [],
  };
  if (inboxTags.isEmpty) {
    return const Cached(<Document>[], fromCache: false);
  }
  return cachedFetch(
    ref,
    key: 'inbox.page$page',
    fetch: () async {
      final result = await client.documents(
        DocumentQuery(
          tagIds: inboxTags.cast<int>().toSet(),
          sortField: SortField.added,
          sortReverse: true,
        ),
        page: page,
        pageSize: 25,
      );
      return result.results;
    },
    encode: (list) => list.map((d) => d.toJson()).toList(),
    decode: (v) => _maps(v).map(Document.fromJson).toList(),
  );
});

/// Total inbox document count.
final inboxTotalProvider = FutureProvider<int>((ref) async {
  final stats = await ref.watch(statisticsProvider.future);
  return stats.data.documentsInbox ?? 0;
});

/// Whether the server has any inbox tag configured.
final hasInboxTagProvider = FutureProvider<bool>((ref) async {
  final stats = await ref.watch(statisticsProvider.future);
  return stats.data.inboxTags.isNotEmpty;
});

List<Map<String, dynamic>> _maps(Object? v) => (v as List).cast<Map<String, dynamic>>();
