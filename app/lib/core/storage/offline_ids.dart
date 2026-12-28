import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../accounts/session.dart';

/// Ids of the documents kept on this device for the active account (offline badge, "Keep offline" toggle).
final offlineIdsProvider = FutureProvider.autoDispose<Set<int>>((ref) async {
  final id = ref.watch(activeAccountProvider).id;
  return {for (final doc in await ref.watch(cacheDbProvider).offlineDocs(id)) doc.docId};
});
