import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import '../../l10n/gen/app_localizations.dart';
import 'labels_providers.dart';

/// Create/edit dialog for a label (tag, correspondent, document type, storage path).
class LabelFormDialog extends ConsumerStatefulWidget {
  const LabelFormDialog({
    super.key,
    required this.form,
    required this.kind,
    required this.lookup,
    required this.onSubmit,
  });

  final LabelFormData form;
  final LabelKind kind;
  final Lookup lookup;
  final Future<void> Function(LabelFormData data) onSubmit;

  @override
  ConsumerState<LabelFormDialog> createState() => _LabelFormDialogState();
}

class _LabelFormDialogState extends ConsumerState<LabelFormDialog> {
  late LabelFormData _form;
  final _formKey = GlobalKey<FormState>();
  Map<String, String?> _errors = {};

  @override
  void initState() {
    super.initState();
    _form = widget.form;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final kind = widget.kind;

    return AlertDialog(
      title: Text(l.labelsCreate),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Name field
              TextFormField(
                decoration: InputDecoration(
                  labelText: 'Name',
                  errorText: _errors['name'],
                ),
                initialValue: _form.name,
                onChanged: (v) => setState(() => _form = _form.copyWith(name: v)),
                validator: (v) => _errors['name'],
              ),
              const SizedBox(height: 12),

              // Matching algorithm (for tags, correspondents, document types)
              if (kind != LabelKind.storagePath) ...[
                DropdownButtonFormField<MatchingAlgorithm>(
                  decoration: const InputDecoration(labelText: 'labelsMatchingAlgorithm'),
                  value: _form.matchingAlgorithm,
                  items: MatchingAlgorithm.values.map((a) => DropdownMenuItem(
                    value: a,
                    child: Text(_algorithmLabel(l, a)),
                  )).toList(),
                  onChanged: (v) => setState(() => _form = _form.copyWith(matchingAlgorithm: v)),
                ),
                const SizedBox(height: 8),
                // Match text (hidden for none/auto)
                if (_form.matchingAlgorithm != MatchingAlgorithm.none &&
                    _form.matchingAlgorithm != MatchingAlgorithm.auto) ...[
                  TextFormField(
                    decoration: InputDecoration(
                      labelText: l.labelsMatchText,
                      errorText: _errors['match'],
                    ),
                    initialValue: _form.match,
                    onChanged: (v) => setState(() => _form = _form.copyWith(match: v)),
                    validator: (v) => _errors['match'],
                  ),
                  const SizedBox(height: 8),
                ],

                // Case-insensitive switch
                SwitchListTile(
                  title: Text(l.labelsInsensitive),
                  value: _form.isInsensitive,
                  onChanged: (v) => setState(() => _form = _form.copyWith(isInsensitive: v)),
                  contentPadding: EdgeInsets.zero,
                ),
              ],

              // Tag-specific fields
              if (kind == LabelKind.tag) ...[
                const SizedBox(height: 12),
                // Color picker
                _ColorPickerField(
                  color: _form.color,
                  onColorChanged: (v) => setState(() => _form = _form.copyWith(color: v)),
                  errorText: _errors['color'],
                ),
                const SizedBox(height: 12),
                // Inbox tag switch
                SwitchListTile(
                  title: Text(l.labelsInboxTag),
                  value: _form.isInboxTag,
                  onChanged: (v) => setState(() => _form = _form.copyWith(isInboxTag: v)),
                  contentPadding: EdgeInsets.zero,
                ),
                const SizedBox(height: 12),
                // Parent tag (for nested tags)
                _ParentTagField(
                  lookup: widget.lookup,
                  parent: _form.parent,
                  onParentChanged: (v) => setState(() => _form = _form.copyWith(parent: v)),
                ),
              ],

              // Storage path-specific fields
              if (kind == LabelKind.storagePath) ...[
                const SizedBox(height: 12),
                TextFormField(
                  decoration: InputDecoration(
                    labelText: l.labelsPathTemplate,
                    errorText: _errors['path'],
                    helperText: l.labelsPathHelp,
                  ),
                  initialValue: _form.path,
                  onChanged: (v) => setState(() => _form = _form.copyWith(path: v)),
                  validator: (v) => _errors['path'],
                ),
              ],

              // Algorithm help text
              if (_form.matchingAlgorithm != MatchingAlgorithm.none &&
                  _form.matchingAlgorithm != MatchingAlgorithm.auto) ...[
                const SizedBox(height: 8),
                Text(
                  _algorithmHelp(l, _form.matchingAlgorithm),
                  style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.actionCancel),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(l.actionSave),
        ),
      ],
    );
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    widget.onSubmit(_form);
  }

  String _algorithmLabel(AppLocalizations l, MatchingAlgorithm algo) {
    return switch (algo) {
      MatchingAlgorithm.none => l.labelsAlgorithmNone,
      MatchingAlgorithm.any => l.labelsAlgorithmAny,
      MatchingAlgorithm.all => l.labelsAlgorithmAll,
      MatchingAlgorithm.literal => l.labelsAlgorithmLiteral,
      MatchingAlgorithm.regex => l.labelsAlgorithmRegex,
      MatchingAlgorithm.fuzzy => l.labelsAlgorithmFuzzy,
      MatchingAlgorithm.auto => l.labelsAlgorithmAuto,
    };
  }

  String _algorithmHelp(AppLocalizations l, MatchingAlgorithm algo) {
    return switch (algo) {
      MatchingAlgorithm.any => l.labelsAlgorithmAnyHelp,
      MatchingAlgorithm.all => l.labelsAlgorithmAllHelp,
      MatchingAlgorithm.literal => l.labelsAlgorithmLiteralHelp,
      MatchingAlgorithm.regex => l.labelsAlgorithmRegexHelp,
      MatchingAlgorithm.fuzzy => l.labelsAlgorithmFuzzyHelp,
      _ => '',
    };
  }
}

/// Color picker field with preset palette + hex input.
class _ColorPickerField extends StatefulWidget {
  const _ColorPickerField({
    required this.color,
    required this.onColorChanged,
    this.errorText,
  });

  final String color;
  final ValueChanged<String> onColorChanged;
  final String? errorText;

  @override
  State<_ColorPickerField> createState() => _ColorPickerFieldState();
}

class _ColorPickerFieldState extends State<_ColorPickerField> {
  late String _hex = widget.color;

  @override
  void didUpdateWidget(covariant _ColorPickerField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _hex = oldWidget.color;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final selectedColor = parseHexColor(_hex);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.labelsColor, style: context.text.labelMedium),
        const SizedBox(height: 8),
        Row(
          children: [
            // Color preview
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: selectedColor ?? Colors.grey,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade400),
              ),
            ),
            const SizedBox(width: 12),
            // Hex input
            Expanded(
              child: TextField(
                decoration: InputDecoration(
                  hintText: l.labelsColorHex,
                  errorText: widget.errorText,
                  helperText: l.labelsColorHexHelp,
                  prefixIcon: const Icon(Icons.palette_outlined, size: 20),
                ),
                initialValue: _hex,
                onChanged: (v) {
                  setState(() => _hex = v);
                  widget.onColorChanged(v);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Preset palette
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in kTagColorPalette)
              GestureDetector(
                onTap: () {
                  setState(() => _hex = c);
                  widget.onColorChanged(c);
                },
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: parseHexColor(c, Colors.grey),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: _hex == c ? Colors.blue : Colors.grey.shade400,
                      width: _hex == c ? 2 : 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Parent tag selector for nested tags.
class _ParentTagField extends StatelessWidget {
  const _ParentTagField({
    required this.lookup,
    required this.parent,
    required this.onParentChanged,
  });

  final Lookup lookup;
  final int? parent;
  final ValueChanged<int?> onParentChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final tags = lookup.tags.values.where((t) => t.kind == LabelKind.tag).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.labelsParent, style: context.text.labelMedium),
        const SizedBox(height: 8),
        DropdownButtonFormField<int?>(
          decoration: const InputDecoration(labelText: 'Parent tag'),
          value: parent,
          items: [
            const DropdownMenuItem(value: null, child: Text('None')),
            for (final t in tags)
              DropdownMenuItem(
                value: t.id,
                child: Text(t.name),
              ),
          ],
          onChanged: onParentChanged,
        ),
      ],
    );
  }
}
