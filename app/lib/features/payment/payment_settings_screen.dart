import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import '../documents/pickers.dart';
import 'iban.dart';
import 'payment_settings.dart';

/// Settings: custom fields that hold IBAN, amount and reference, and the user's own IBANs (per account).
class PaymentSettingsScreen extends ConsumerWidget {
  const PaymentSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final settings = ref.watch(paymentSettingsProvider);
    final notifier = ref.read(paymentSettingsProvider.notifier);
    final async = ref.watch(customFieldsProvider);
    final fields = async.value?.data ?? const <CustomField>[];

    Widget mapping(
      IconData icon,
      String title,
      int? selected,
      Set<CustomFieldType> types,
      PaymentSettings Function(PaymentSettings, int?) apply,
    ) {
      final candidates = {for (final f in fields.where((f) => types.contains(f.dataType))) f.id: f.name};
      final name = selected == null
          ? l.docsNone
          : fields.where((f) => f.id == selected).firstOrNull?.name ?? '#$selected';
      return ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(candidates.isEmpty && selected == null && !async.isLoading ? l.paymentNoFields : name),
        trailing: async.isLoading && fields.isEmpty
            ? const CircularProgressIndicator.adaptive()
            : const Icon(Icons.chevron_right),
        enabled: candidates.isNotEmpty || selected != null,
        onTap: () async {
          final result = await pickItems(context, title, candidates, initial: {?selected}, clearable: true);
          if (result != null) await notifier.update((s) => apply(s, result.firstOrNull));
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(l.paymentSettings)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(l.paymentSettingsIntro, style: context.text.bodyMedium),
          ),
          mapping(Icons.account_balance_outlined, l.paymentFieldIban, settings.ibanField, {
            CustomFieldType.string,
          }, (s, id) => s.copyWith(ibanField: id)),
          mapping(Icons.euro, l.paymentFieldAmount, settings.amountField, {
            CustomFieldType.monetary,
            CustomFieldType.float,
            CustomFieldType.integer,
          }, (s, id) => s.copyWith(amountField: id)),
          mapping(Icons.tag, l.paymentFieldReference, settings.referenceField, {
            CustomFieldType.string,
          }, (s, id) => s.copyWith(referenceField: id)),
          const Divider(),
          ListTile(
            title: Text(l.paymentOwnIbans, style: context.text.titleSmall),
            subtitle: Text(l.paymentOwnIbansHint),
            trailing: IconButton(
              tooltip: l.paymentOwnIbanAdd,
              icon: const Icon(Icons.add),
              onPressed: () => showDialog<void>(context: context, builder: (_) => const _AddIbanDialog()),
            ),
          ),
          if (settings.ownIbans.isEmpty)
            ListTile(
              title: Text(l.paymentOwnIbansEmpty, style: TextStyle(color: context.colors.onSurfaceVariant)),
            )
          else
            for (final iban in settings.ownIbans)
              ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: Text(Iban.format(iban)),
                trailing: IconButton(
                  tooltip: l.actionDelete,
                  icon: Icon(Icons.delete_outline, color: context.colors.error),
                  onPressed: () => notifier.removeOwnIban(iban),
                ),
              ),
        ],
      ),
    );
  }
}

class _AddIbanDialog extends ConsumerStatefulWidget {
  const _AddIbanDialog();
  @override
  ConsumerState<_AddIbanDialog> createState() => _AddIbanDialogState();
}

class _AddIbanDialogState extends ConsumerState<_AddIbanDialog> {
  final controller = TextEditingController();
  bool invalid = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (await ref.read(paymentSettingsProvider.notifier).addOwnIban(controller.text)) {
      if (mounted) Navigator.pop(context);
    } else {
      setState(() => invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.paymentOwnIbanAdd),
      content: TextField(
        controller: controller,
        autofocus: true,
        autocorrect: false,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(labelText: l.paymentIban, errorText: invalid ? l.paymentErrIban : null),
        onChanged: (_) => setState(() => invalid = false),
        onSubmitted: (_) => submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.actionCancel)),
        FilledButton(onPressed: submit, child: Text(l.actionSave)),
      ],
    );
  }
}
