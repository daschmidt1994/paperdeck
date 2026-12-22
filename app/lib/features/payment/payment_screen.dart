import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import '../documents/document_results.dart';
import 'amount.dart';
import 'epc_qr.dart';
import 'girocode_qr.dart';
import 'iban.dart';
import 'payment_extractor.dart';
import 'payment_settings.dart';
import 'payment_write_back.dart';

enum _Mode { remittance, reference }

/// Review screen: shows what was detected in the document, lets the user correct it and renders the GiroCode.
class PaymentScreen extends ConsumerStatefulWidget {
  const PaymentScreen({super.key, required this.document});
  final Document document;
  @override
  ConsumerState<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends ConsumerState<PaymentScreen> {
  late Future<PaymentDraft> draft = _load();

  Future<PaymentDraft> _load() async {
    final lookup = await ref.read(lookupProvider.future);
    var doc = widget.document;
    var content = doc.content;
    if (content == null) {
      try {
        content = (await ref.read(clientProvider).document(doc.id)).content;
      } on ApiException {
        // Without the OCR text the form simply starts with what the custom fields and the correspondent provide.
      }
    }
    return PaymentExtractor.extract(
      doc: doc,
      fields: lookup.customFields,
      settings: ref.read(paymentSettingsProvider),
      content: content,
      correspondent: lookup.correspondents[doc.correspondent]?.name,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FutureBuilder<PaymentDraft>(
      future: draft,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(title: Text(l.paymentTitle)),
            body: ErrorView(error: snapshot.error!, onRetry: () => setState(() => draft = _load())),
          );
        }
        if (!snapshot.hasData) {
          return Scaffold(
            appBar: AppBar(title: Text(l.paymentTitle)),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        return PaymentForm(
          document: widget.document,
          draft: snapshot.data!,
          decimalSeparator: Localizations.localeOf(context).languageCode == 'de' ? ',' : '.',
        );
      },
    );
  }
}

class PaymentForm extends ConsumerStatefulWidget {
  const PaymentForm({super.key, required this.document, required this.draft, required this.decimalSeparator});
  final Document document;
  final String decimalSeparator;
  final PaymentDraft draft;
  @override
  ConsumerState<PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends ConsumerState<PaymentForm> {
  PaymentDraft get draft => widget.draft;
  final form = GlobalKey<FormState>();
  String get comma => widget.decimalSeparator;
  late final String initialAmount = draft.amountCents == null
      ? ''
      : formatAmountCents(draft.amountCents!).replaceAll('.', comma);
  late final name = TextEditingController(text: draft.name ?? '');
  late final iban = TextEditingController(text: draft.iban == null ? '' : Iban.format(draft.iban!));
  late final bic = TextEditingController(text: draft.bic ?? '');
  late final amount = TextEditingController(text: initialAmount);
  late final remittance = TextEditingController(text: draft.remittance ?? '');
  late final reference = TextEditingController(text: draft.reference ?? '');
  late final controllers = [name, iban, bic, amount, remittance, reference];
  _Mode mode = _Mode.remittance;
  bool saveToDocument = false;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    for (final c in controllers) {
      c.addListener(_changed);
    }
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    for (final c in controllers) {
      c.dispose();
    }
    super.dispose();
  }

  // --- values -------------------------------------------------------------------------------------------------

  /// Null for an empty field, -1 for text that is not a valid amount.
  int? get amountCents {
    if (amount.text.trim().isEmpty) return null;
    final cents = parseAmountCents(amount.text);
    return cents == null || cents > maxAmountCents ? -1 : cents;
  }

  String get activeText => (mode == _Mode.remittance ? remittance : reference).text.trim();

  /// The payload, or the reason why there is none yet.
  ({String? payload, EpcProblem? problem}) get epc {
    if (amountCents == -1) return (payload: null, problem: EpcProblem.amount);
    try {
      return (
        payload: EpcPayload.build(
          name: name.text,
          iban: iban.text,
          bic: bic.text,
          amountCents: amountCents,
          reference: mode == _Mode.reference ? reference.text : null,
          remittance: mode == _Mode.remittance ? remittance.text : null,
        ),
        problem: null,
      );
    } on EpcException catch (e) {
      return (payload: null, problem: e.problem);
    }
  }

  // --- source hints ------------------------------------------------------------------------------------------

  String? hint(PaymentField field, String current, String initial, {bool Function(String, String)? same}) {
    final text = current.trim();
    if (text.isEmpty) return null;
    final source = draft.sources[field];
    final unchanged = (same ?? (a, b) => a.trim() == b.trim())(text, initial);
    if (source == null || !unchanged) return context.l10n.paymentSourceManual;
    return switch (source.kind) {
      PaymentSourceKind.customField => context.l10n.paymentSourceField(source.fieldName ?? ''),
      PaymentSourceKind.ocr => context.l10n.paymentSourceOcr,
      PaymentSourceKind.correspondent => context.l10n.paymentSourceCorrespondent,
      PaymentSourceKind.title => context.l10n.paymentSourceTitle,
    };
  }

  // --- actions ------------------------------------------------------------------------------------------------

  Future<void> copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showSnack(context, context.l10n.paymentCopied);
  }

  String get allText {
    final l = context.l10n;
    final cents = amountCents;
    return [
      '${l.paymentName}: ${name.text.trim()}',
      '${l.paymentIban}: ${Iban.format(iban.text)}',
      if (bic.text.trim().isNotEmpty) 'BIC: ${bic.text.trim()}',
      if (cents != null && cents > 0) '${l.paymentAmount}: $formattedAmount',
      if (activeText.isNotEmpty)
        '${mode == _Mode.remittance ? l.paymentModeRemittance : l.paymentModeReference}: $activeText',
    ].join('\n');
  }

  String get formattedAmount => formatAmountCents(amountCents!).replaceAll('.', comma);

  Future<void> share(String payload) async {
    final box = context.findRenderObject()! as RenderBox;
    try {
      final png = await renderQrPng(payload);
      final dir = await getTemporaryDirectory();
      final file = await File(p.join(dir.path, 'girocode.png')).writeAsBytes(png, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  bool get canWriteBack {
    final settings = ref.read(paymentSettingsProvider);
    return widget.document.userCanChange && settings.hasMapping;
  }

  /// Writes the confirmed values into the mapped custom fields. Returns false when it failed and the screen stays.
  Future<bool> writeBack() async {
    final lookup = ref.read(lookupProvider).value ?? const Lookup();
    final cents = amountCents;
    final fields = customFieldsWithPayment(
      doc: widget.document,
      fields: lookup.customFields,
      settings: ref.read(paymentSettingsProvider),
      iban: Iban.normalize(iban.text),
      amountCents: cents != null && cents > 0 ? cents : null,
      reference: activeText,
    );
    if (fields == null) return true;
    setState(() => saving = true);
    try {
      await ref.read(clientProvider).updateDocument(widget.document.id, {'custom_fields': fields});
      invalidateDocuments(ref);
      if (mounted) showSnack(context, context.l10n.paymentSavedToDoc);
      return true;
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // --- UI -----------------------------------------------------------------------------------------------------

  Widget copyButton(TextEditingController c, {String Function(String)? transform}) => IconButton(
    tooltip: context.l10n.paymentCopy,
    icon: const Icon(Icons.copy_outlined, size: 20),
    onPressed: c.text.trim().isEmpty ? null : () => copy(transform == null ? c.text.trim() : transform(c.text)),
  );

  String? validateMax(String? value, int max) =>
      (value ?? '').trim().length > max ? context.l10n.paymentErrMax(max) : null;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final result = epc;
    final settings = ref.watch(paymentSettingsProvider);
    final ibanChoices = draft.ibanCandidates.where((c) => c != Iban.normalize(iban.text)).toList();
    final theme = Theme.of(context);
    return PopScope(
      canPop: !saveToDocument,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || saving) return;
        if (form.currentState?.validate() == false) return;
        if (await writeBack() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(l.paymentTitle)),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (saving) const LinearProgressIndicator(),
              Text(l.paymentIntro, style: context.text.bodyMedium),
              const SizedBox(height: 16),
              Form(
                key: form,
                autovalidateMode: AutovalidateMode.always,
                child: Column(
                  spacing: 16,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: name,
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: l.paymentName,
                        helperText: hint(PaymentField.name, name.text, draft.name ?? ''),
                        suffixIcon: copyButton(name),
                      ),
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? l.paymentErrRequired : validateMax(v, EpcPayload.maxName),
                    ),
                    TextFormField(
                      controller: iban,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      inputFormatters: [_IbanFormatter()],
                      decoration: InputDecoration(
                        labelText: l.paymentIban,
                        helperText: hint(
                          PaymentField.iban,
                          iban.text,
                          draft.iban ?? '',
                          same: (a, b) => Iban.normalize(a) == Iban.normalize(b),
                        ),
                        suffixIcon: copyButton(iban, transform: Iban.format),
                      ),
                      validator: (v) => Iban.isValid(v ?? '') ? null : l.paymentErrIban,
                    ),
                    if (ibanChoices.isNotEmpty)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.paymentIbanChoose, style: context.text.bodySmall),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final choice in ibanChoices)
                                ActionChip(
                                  label: Text(Iban.format(choice)),
                                  onPressed: () => iban.text = Iban.format(choice),
                                ),
                            ],
                          ),
                        ],
                      ),
                    TextFormField(
                      controller: bic,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: l.paymentBic,
                        helperText: hint(PaymentField.bic, bic.text, draft.bic ?? ''),
                        suffixIcon: copyButton(bic),
                      ),
                      validator: (v) {
                        final code = (v ?? '').replaceAll(' ', '');
                        return code.isEmpty || Iban.isValidBic(code) ? null : l.paymentErrBic;
                      },
                    ),
                    TextFormField(
                      controller: amount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: l.paymentAmount,
                        helperText:
                            hint(
                              PaymentField.amount,
                              amount.text,
                              initialAmount,
                              same: (a, b) => parseAmountCents(a) == parseAmountCents(b),
                            ) ??
                            l.paymentAmountHint,
                        helperMaxLines: 2,
                        suffixIcon: copyButton(amount),
                      ),
                      validator: (v) => amountCents == -1 ? l.paymentErrAmount : null,
                    ),
                    SegmentedButton<_Mode>(
                      segments: [
                        ButtonSegment(value: _Mode.remittance, label: Text(l.paymentModeRemittance)),
                        ButtonSegment(value: _Mode.reference, label: Text(l.paymentModeReference)),
                      ],
                      selected: {mode},
                      onSelectionChanged: (s) => setState(() => mode = s.first),
                    ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: mode == _Mode.remittance
                          ? _textField(
                              key: const ValueKey('remittance'),
                              controller: remittance,
                              label: l.paymentModeRemittance,
                              field: PaymentField.remittance,
                              initial: draft.remittance ?? '',
                              max: EpcPayload.maxRemittance,
                              lines: 3,
                            )
                          : _textField(
                              key: const ValueKey('reference'),
                              controller: reference,
                              label: l.paymentModeReference,
                              field: PaymentField.reference,
                              initial: draft.reference ?? '',
                              max: EpcPayload.maxReference,
                              lines: 1,
                            ),
                    ),
                    Text(l.paymentModeHint, style: context.text.bodySmall),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                alignment: Alignment.topCenter,
                child: result.payload != null
                    ? Column(
                        children: [
                          Center(
                            child: GiroCodeQr(payload: result.payload!, size: 260, semanticLabel: l.paymentQrLabel),
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                icon: const Icon(Icons.copy_all_outlined),
                                label: Text(l.paymentCopyAll),
                                onPressed: () => copy(allText),
                              ),
                              Builder(
                                builder: (context) => FilledButton.tonalIcon(
                                  icon: const Icon(Icons.ios_share),
                                  label: Text(l.actionShare),
                                  onPressed: () => share(result.payload!),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.qr_code_2, color: theme.colorScheme.onSurfaceVariant),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                result.problem == EpcProblem.tooLong ? l.paymentErrTooLong : l.paymentQrUnavailable,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              if (canWriteBack && settings.hasMapping) ...[
                const SizedBox(height: 16),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: saveToDocument,
                  title: Text(l.paymentSaveToDoc),
                  subtitle: Text(l.paymentSaveToDocHint),
                  onChanged: saving ? null : (v) => setState(() => saveToDocument = v ?? false),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _textField({
    required Key key,
    required TextEditingController controller,
    required String label,
    required PaymentField field,
    required String initial,
    required int max,
    required int lines,
  }) => TextFormField(
    key: key,
    controller: controller,
    minLines: 1,
    maxLines: lines,
    decoration: InputDecoration(
      labelText: label,
      helperText: hint(field, controller.text, initial),
      counterText: '${controller.text.trim().length}/$max',
      suffixIcon: copyButton(controller),
    ),
    validator: (v) => validateMax(v, max),
  );
}

/// Upper case IBAN in groups of four; the cursor stays behind the same character when text is edited in the middle.
class _IbanFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final cursor = newValue.selection.baseOffset.clamp(0, newValue.text.length);
    final before = Iban.normalize(newValue.text.substring(0, cursor)).length;
    final grouped = Iban.format(newValue.text);
    var offset = 0;
    var seen = 0;
    while (offset < grouped.length && seen < before) {
      if (grouped[offset] != ' ') seen++;
      offset++;
    }
    return TextEditingValue(
      text: grouped,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}
