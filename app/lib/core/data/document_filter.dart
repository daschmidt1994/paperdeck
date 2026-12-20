import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/document_query.dart';
import '../storage/app_settings.dart';

/// Current filter/sort state of the Documents tab. Other screens (dashboard, labels, saved views) set it and
/// then switch to the Documents tab, so "show documents with this tag" is one tap.
class DocumentQueryNotifier extends Notifier<DocumentQuery> {
  @override
  DocumentQuery build() {
    final s = ref.read(appSettingsProvider);
    return DocumentQuery(sortField: s.sortField, sortReverse: s.sortReverse);
  }

  void set(DocumentQuery query) => state = query;

  void update(DocumentQuery Function(DocumentQuery) change) => state = change(state);

  /// Clears all filters but keeps the sort order.
  void reset() => state = DocumentQuery(sortField: state.sortField, sortReverse: state.sortReverse);
}

final documentQueryProvider = NotifierProvider<DocumentQueryNotifier, DocumentQuery>(DocumentQueryNotifier.new);
