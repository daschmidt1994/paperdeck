import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/widgets/common.dart';
import 'labels_providers.dart';

/// Both editors keep the entered values and any field errors on screen until the write succeeds.
abstract class EditorState<T extends ConsumerStatefulWidget> extends ConsumerState<T> {
  late final PaperlessClient client;

  @override
  void initState() {
    super.initState();
    // A draft belongs to the account that opened it, even before its first save.
    client = ref.read(clientProvider);
  }

  final errors = <String, String>{};
  bool busy = false;

  LabelKind? get kind;
  String get title;
  String get initialName;
  late String name = initialName;
  List<Widget> fields();
  Map<String, String> validate();
  Future<void> write(PaperlessClient client);

  void clearError(String key) {
    if (errors.containsKey(key)) setState(() => errors.remove(key));
  }

  InputDecoration decoration(String field, String label) =>
      InputDecoration(labelText: label, errorText: errors[field], errorMaxLines: 5);

  void showFailure(Object error) {
    if (error is ApiException && error.kind == ApiErrorKind.validation) {
      for (final entry in error.fieldErrors.entries) {
        final message = entry.value.join('\n');
        var key = entry.key;
        if (key == 'error' || key == 'non_field_errors') {
          if (message.contains('extra_data')) {
            key = 'extra_data';
          } else if (message.toLowerCase().contains('name')) {
            key = 'name';
          }
        }
        errors[key] = message;
      }
    }
    showErrorSnack(context, error);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      errors
        ..clear()
        ..addAll(validate());
    });
    if (errors.isNotEmpty) {
      showSnack(context, errors.values.first);
      return;
    }
    setState(() => busy = true);
    try {
      await write(client);
      if (!mounted) return;
      invalidateLabels(ref, kind);
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showFailure(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [TextButton(onPressed: busy ? null : _save, child: Text(context.l10n.actionSave))],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: AbsorbPointer(
                absorbing: busy,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      TextFormField(
                        initialValue: name,
                        decoration: decoration('name', context.l10n.labelsName),
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.next,
                        onChanged: (value) {
                          name = value;
                          clearError('name');
                        },
                      ),
                      ...fields(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
