import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../accounts/session.dart';
import 'app_settings.dart';

/// Saved views whose documents are kept on this device, per account (saved view ids belong to one server).
/// Stored in SharedPreferences, not in the cache DB, so "Delete local data" keeps the choice.
class OfflineViewsNotifier extends Notifier<Set<int>> {
  String get _key => 'offlineViews.${ref.read(activeAccountProvider).id}';

  @override
  Set<int> build() {
    ref.watch(activeAccountProvider.select((a) => a.id));
    final raw = ref.watch(sharedPreferencesProvider).getStringList(_key) ?? const [];
    return {for (final v in raw) ?int.tryParse(v)};
  }

  Future<void> set(Set<int> ids) async {
    state = {...ids};
    final prefs = ref.read(sharedPreferencesProvider);
    if (ids.isEmpty) {
      await prefs.remove(_key);
    } else {
      await prefs.setStringList(_key, [for (final id in ids.toList()..sort()) '$id']);
    }
  }

  Future<void> toggle(int id, bool on) => set(on ? {...state, id} : ({...state}..remove(id)));
}

final offlineViewsProvider = NotifierProvider<OfflineViewsNotifier, Set<int>>(OfflineViewsNotifier.new);
