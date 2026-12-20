import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/accounts/session.dart';
import '../../core/storage/app_settings.dart';

/// Default metadata for scanned receipts. Label ids are server specific, so they are kept per account.
class ReceiptDefaults {
  const ReceiptDefaults({this.tags = const {}, this.correspondent, this.documentType});
  final Set<int> tags;
  final int? correspondent;
  final int? documentType;

  ReceiptDefaults copyWith({Set<int>? tags, Object? correspondent = _keep, Object? documentType = _keep}) =>
      ReceiptDefaults(
        tags: tags ?? this.tags,
        correspondent: identical(correspondent, _keep) ? this.correspondent : correspondent as int?,
        documentType: identical(documentType, _keep) ? this.documentType : documentType as int?,
      );

  static String _key(String accountId, String name) => 'receipts.$accountId.$name';

  static ReceiptDefaults load(SharedPreferences p, String accountId) => ReceiptDefaults(
    tags: {for (final id in p.getStringList(_key(accountId, 'tags')) ?? const <String>[]) ?int.tryParse(id)},
    correspondent: p.getInt(_key(accountId, 'correspondent')),
    documentType: p.getInt(_key(accountId, 'documentType')),
  );

  Future<void> save(SharedPreferences p, String accountId) async {
    await p.setStringList(_key(accountId, 'tags'), [for (final id in tags) '$id']);
    for (final (name, value) in [('correspondent', correspondent), ('documentType', documentType)]) {
      if (value == null) {
        await p.remove(_key(accountId, name));
      } else {
        await p.setInt(_key(accountId, name), value);
      }
    }
  }
}

const Object _keep = Object();

class ReceiptDefaultsNotifier extends Notifier<ReceiptDefaults> {
  @override
  ReceiptDefaults build() =>
      ReceiptDefaults.load(ref.watch(sharedPreferencesProvider), ref.watch(activeAccountProvider).id);

  Future<void> update(ReceiptDefaults Function(ReceiptDefaults) change) async {
    final account = ref.read(activeAccountProvider).id;
    state = change(state);
    await state.save(ref.read(sharedPreferencesProvider), account);
  }
}

final receiptDefaultsProvider = NotifierProvider<ReceiptDefaultsNotifier, ReceiptDefaults>(ReceiptDefaultsNotifier.new);
