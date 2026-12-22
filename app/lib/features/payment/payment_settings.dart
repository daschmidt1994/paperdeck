import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/accounts/session.dart';
import '../../core/storage/app_settings.dart';
import 'iban.dart';

/// Per account settings of the GiroCode feature: which custom fields hold IBAN, amount and reference, and which
/// IBANs belong to the user (they are skipped when an IBAN is read from the OCR text).
class PaymentSettings {
  const PaymentSettings({this.ibanField, this.amountField, this.referenceField, this.ownIbans = const []});
  final int? ibanField;
  final int? amountField;
  final int? referenceField;
  final List<String> ownIbans;

  PaymentSettings copyWith({
    Object? ibanField = _keep,
    Object? amountField = _keep,
    Object? referenceField = _keep,
    List<String>? ownIbans,
  }) => PaymentSettings(
    ibanField: identical(ibanField, _keep) ? this.ibanField : ibanField as int?,
    amountField: identical(amountField, _keep) ? this.amountField : amountField as int?,
    referenceField: identical(referenceField, _keep) ? this.referenceField : referenceField as int?,
    ownIbans: ownIbans ?? this.ownIbans,
  );

  bool get hasMapping => ibanField != null || amountField != null || referenceField != null;

  static String _key(String accountId, String name) => 'payment.$accountId.$name';

  static PaymentSettings load(SharedPreferences p, String accountId) => PaymentSettings(
    ibanField: p.getInt(_key(accountId, 'ibanField')),
    amountField: p.getInt(_key(accountId, 'amountField')),
    referenceField: p.getInt(_key(accountId, 'referenceField')),
    ownIbans: p.getStringList(_key(accountId, 'ownIbans')) ?? const [],
  );

  Future<void> save(SharedPreferences p, String accountId) async {
    for (final (name, value) in [
      ('ibanField', ibanField),
      ('amountField', amountField),
      ('referenceField', referenceField),
    ]) {
      if (value == null) {
        await p.remove(_key(accountId, name));
      } else {
        await p.setInt(_key(accountId, name), value);
      }
    }
    await p.setStringList(_key(accountId, 'ownIbans'), ownIbans);
  }
}

const Object _keep = Object();

class PaymentSettingsNotifier extends Notifier<PaymentSettings> {
  @override
  PaymentSettings build() =>
      PaymentSettings.load(ref.watch(sharedPreferencesProvider), ref.watch(activeAccountProvider).id);

  Future<void> update(PaymentSettings Function(PaymentSettings) change) async {
    final account = ref.read(activeAccountProvider).id;
    state = change(state);
    await state.save(ref.read(sharedPreferencesProvider), account);
  }

  /// Adds a valid IBAN (stored normalised). Returns false for an invalid one.
  Future<bool> addOwnIban(String input) async {
    if (!Iban.isValid(input)) return false;
    final iban = Iban.normalize(input);
    if (!state.ownIbans.contains(iban)) await update((s) => s.copyWith(ownIbans: [...s.ownIbans, iban]));
    return true;
  }

  Future<void> removeOwnIban(String iban) => update((s) => s.copyWith(ownIbans: [...s.ownIbans]..remove(iban)));
}

final paymentSettingsProvider = NotifierProvider<PaymentSettingsNotifier, PaymentSettings>(PaymentSettingsNotifier.new);
