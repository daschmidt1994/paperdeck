import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import '../documents/pickers.dart';
import 'receipt_defaults.dart';

/// Settings: default tags, correspondent and document type for scanned receipts (per account).
class ReceiptDefaultsScreen extends ConsumerWidget {
  const ReceiptDefaultsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final defaults = ref.watch(receiptDefaultsProvider);
    final notifier = ref.read(receiptDefaultsProvider.notifier);

    Widget row(
      LabelKind kind,
      IconData icon,
      Set<int> selected,
      ReceiptDefaults Function(ReceiptDefaults, Set<int>) apply,
    ) {
      final async = ref.watch(labelsProvider(kind));
      final labels = {for (final label in async.value?.data ?? const <Label>[]) label.id: label};
      final multi = kind == LabelKind.tag;
      return ListTile(
        leading: Icon(icon),
        title: Text(kind.title(context)),
        subtitle: Text(selectedNames(labels, selected, l.docsNone), maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: async.isLoading && labels.isEmpty
            ? const CircularProgressIndicator.adaptive()
            : const Icon(Icons.chevron_right),
        enabled: labels.isNotEmpty,
        onTap: () async {
          final result = await pickItems(
            context,
            kind.title(context),
            labelNames(labels),
            initial: selected,
            multi: multi,
            clearable: !multi,
          );
          if (result != null) await notifier.update((d) => apply(d, result));
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(l.receiptsSettings)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(l.receiptsSettingsHint, style: context.text.bodyMedium),
          ),
          row(LabelKind.tag, Icons.sell_outlined, defaults.tags, (d, ids) => d.copyWith(tags: ids)),
          row(LabelKind.correspondent, Icons.person_outline, {
            ?defaults.correspondent,
          }, (d, ids) => d.copyWith(correspondent: ids.firstOrNull)),
          row(LabelKind.documentType, Icons.description_outlined, {
            ?defaults.documentType,
          }, (d, ids) => d.copyWith(documentType: ids.firstOrNull)),
        ],
      ),
    );
  }
}
