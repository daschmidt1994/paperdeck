import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/models.dart';
import '../../core/api/paperless_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../l10n/gen/app_localizations.dart';
import 'editor.dart';
import 'labels_providers.dart';

class LabelForm extends ConsumerStatefulWidget {
  const LabelForm({super.key, required this.kind, this.label, this.tags = const []});

  final LabelKind kind;
  final Label? label;
  final List<Label> tags;

  @override
  ConsumerState<LabelForm> createState() => _LabelFormState();
}

class _LabelFormState extends EditorState<LabelForm> {
  @override
  LabelKind get kind => widget.kind;
  @override
  String get initialName => widget.label?.name ?? '';
  @override
  String get title {
    final l = context.l10n;
    final create = widget.label == null;
    return switch (kind) {
      LabelKind.tag => create ? l.labelsNewTag : l.labelsEditTag,
      LabelKind.correspondent => create ? l.labelsNewCorrespondent : l.labelsEditCorrespondent,
      LabelKind.documentType => create ? l.labelsNewDocumentType : l.labelsEditDocumentType,
      LabelKind.storagePath => create ? l.labelsNewStoragePath : l.labelsEditStoragePath,
    };
  }

  late var _algorithm = widget.label?.matchingAlgorithm ?? MatchingAlgorithm.auto;
  late var _match = widget.label?.match ?? '';
  late var _insensitive = widget.label?.isInsensitive ?? true;
  late var _inbox = widget.label?.isInboxTag ?? false;
  late var _parent = widget.label?.parent;
  late final _parents = parentCandidates(widget.tags, widget.label?.id);
  late final _color = TextEditingController(text: widget.label?.color ?? kTagColorPalette.first);
  late var _path = widget.label?.path ?? '';
  int? _document;
  String? _preview;

  @override
  void dispose() {
    _color.dispose();
    super.dispose();
  }

  Label get _value => Label(
    id: widget.label?.id ?? 0,
    name: name.trim(),
    kind: kind,
    matchingAlgorithm: _algorithm,
    match: usesMatch(_algorithm) ? _match.trim() : '',
    isInsensitive: _insensitive,
    isInboxTag: _inbox,
    parent: _parent,
    color: parseColorHex(_color.text),
    path: _path.trim(),
  );

  @override
  Map<String, String> validate() => validateLabel(context.l10n, _value);

  @override
  Future<void> write(PaperlessClient client) async {
    if (widget.label == null) {
      await client.createLabel(_value);
    } else {
      await client.updateLabel(_value);
    }
  }

  (String, String) _description(AppLocalizations l, MatchingAlgorithm algorithm) => switch (algorithm) {
    MatchingAlgorithm.none => (l.labelsAlgorithmNone, l.labelsAlgorithmNoneHelp),
    MatchingAlgorithm.any => (l.labelsAlgorithmAny, l.labelsAlgorithmAnyHelp),
    MatchingAlgorithm.all => (l.labelsAlgorithmAll, l.labelsAlgorithmAllHelp),
    MatchingAlgorithm.literal => (l.labelsAlgorithmLiteral, l.labelsAlgorithmLiteralHelp),
    MatchingAlgorithm.regex => (l.labelsAlgorithmRegex, l.labelsAlgorithmRegexHelp),
    MatchingAlgorithm.fuzzy => (l.labelsAlgorithmFuzzy, l.labelsAlgorithmFuzzyHelp),
    MatchingAlgorithm.auto => (l.labelsAlgorithmAuto, l.labelsAlgorithmAutoHelp),
  };

  @override
  List<Widget> fields() {
    final l = context.l10n;
    return [
      if (kind == LabelKind.tag) ..._tagFields(l),
      if (kind == LabelKind.storagePath) ..._pathFields(l),
      DropdownButtonFormField<MatchingAlgorithm>(
        initialValue: _algorithm,
        isExpanded: true,
        decoration: decoration(
          'matching_algorithm',
          l.labelsMatchingAlgorithm,
        ).copyWith(helperText: _description(l, _algorithm).$2, helperMaxLines: 5),
        items: [
          for (final a in MatchingAlgorithm.values) DropdownMenuItem(value: a, child: Text(_description(l, a).$1)),
        ],
        onChanged: (value) => setState(() {
          _algorithm = value!;
          errors
            ..remove('matching_algorithm')
            ..remove('match');
        }),
      ),
      if (usesMatch(_algorithm))
        TextFormField(
          key: const ValueKey('match'),
          initialValue: _match,
          decoration: decoration('match', l.labelsMatchText),
          autocorrect: false,
          onChanged: (value) {
            _match = value;
            clearError('match');
          },
        ),
      SwitchListTile(
        title: Text(l.labelsInsensitive),
        value: _insensitive,
        contentPadding: EdgeInsets.zero,
        subtitle: _switchError('is_insensitive'),
        onChanged: (v) => setState(() {
          _insensitive = v;
          errors.remove('is_insensitive');
        }),
      ),
    ];
  }

  Widget? _switchError(String field) =>
      errors[field] == null ? null : Text(errors[field]!, style: TextStyle(color: context.colors.error));

  List<Widget> _tagFields(AppLocalizations l) {
    final hex = parseColorHex(_color.text);
    return [
      Text(l.labelsColor, style: context.text.titleSmall),
      Wrap(
        children: [
          for (final swatch in kTagColorPalette)
            IconButton(
              tooltip: swatch,
              onPressed: () => setState(() {
                _color.text = swatch;
                errors.remove('color');
              }),
              icon: CircleAvatar(
                radius: 16,
                backgroundColor: parseHexColor(swatch, context.colors.surface),
                child: hex == swatch ? const Icon(Icons.check, size: 20) : null,
              ),
            ),
        ],
      ),
      TextFormField(
        controller: _color,
        autocorrect: false,
        decoration: decoration(
          'color',
          l.labelsColorHex,
        ).copyWith(prefixIcon: Icon(Icons.circle, color: parseHexColor(hex, context.colors.outline))),
        onChanged: (_) => setState(() => errors.remove('color')),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(l.labelsInboxTag),
        subtitle: _switchError('is_inbox_tag') ?? Text(l.labelsInboxHelp),
        value: _inbox,
        onChanged: (v) => setState(() {
          _inbox = v;
          errors.remove('is_inbox_tag');
        }),
      ),
      DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: _parent ?? 0,
        decoration: decoration('parent', l.labelsParent),
        items: [
          DropdownMenuItem(value: 0, child: Text(l.labelsNoParent)),
          if (_parent != null && !_parents.any((t) => t.id == _parent))
            DropdownMenuItem(value: _parent, child: Text('#$_parent')),
          for (final tag in _parents)
            DropdownMenuItem(
              value: tag.id,
              child: Text(tag.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => setState(() {
          _parent = v == 0 ? null : v;
          errors.remove('parent');
        }),
      ),
    ];
  }

  List<Widget> _pathFields(AppLocalizations l) => [
    TextFormField(
      initialValue: _path,
      maxLines: 3,
      minLines: 1,
      autocorrect: false,
      decoration: decoration('path', l.labelsPathTemplate),
      onChanged: (v) => setState(() {
        _path = v;
        _preview = null;
        errors.remove('path');
      }),
    ),
    Text(l.labelsPathHelp, style: context.text.bodyMedium),
    const SelectableText('{{ created_year }}/{{ correspondent }}/{{ title }}'),
    Row(
      children: [
        Expanded(
          child: TextFormField(
            keyboardType: TextInputType.number,
            decoration: decoration('document', l.labelsTestDocument),
            onChanged: (v) => setState(() {
              _document = int.tryParse(v.trim());
              _preview = null;
              errors.remove('document');
            }),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: _test, child: Text(l.labelsTestPath)),
      ],
    ),
    if (_preview != null)
      SelectableText(_preview!, style: context.text.bodyLarge?.copyWith(color: context.colors.primary)),
  ];

  Future<void> _test() async {
    final l = context.l10n;
    setState(() {
      _preview = null;
      errors
        ..remove('path')
        ..remove('document');
      if (_path.trim().isEmpty) errors['path'] = l.labelsValidationPathRequired;
      if ((_document ?? 0) <= 0) errors['document'] = l.labelsInvalidDocument;
    });
    if (errors.containsKey('path') || errors.containsKey('document')) return;
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    try {
      final result = await client.testStoragePath(_path.trim(), _document!);
      if (result.isEmpty) {
        errors['path'] = l.labelsValidationPathInvalid;
      } else {
        _preview = result;
      }
    } catch (e) {
      if (mounted) showFailure(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
