import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/accounts/session.dart';
import '../../core/api/models.dart';
import '../../core/data/repository.dart';
import '../../core/widgets/common.dart';
import '../documents/pickers.dart';
import '../upload/upload_controller.dart';
import '../upload/upload_queue.dart';
import 'receipt_defaults.dart';
import 'receipt_download.dart';
import 'rksv.dart';
import 'rksv_pdf.dart';

/// A receipt ready for review: the file, a suggested title and creation date.
class PreparedReceipt {
  const PreparedReceipt({
    required this.bytes,
    required this.fileName,
    required this.type,
    required this.title,
    this.created,
  });
  final Uint8List bytes;
  final String fileName;
  final ReceiptFileType type;
  final String title;
  final DateTime? created;
}

/// Scan → classify → (download | generate PDF) → review → hand over to the upload queue.
Future<void> startReceiptFlow(BuildContext context) async {
  final scope = ProviderScope.containerOf(context, listen: false);
  final account = scope.read(activeAccountProvider).id;
  final raw = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const ReceiptScanPage()));
  if (raw == null || !context.mounted) return;
  final prepared = await _prepare(context, ReceiptCode.classify(raw));
  if (prepared == null || !context.mounted) return;
  final metadata = await Navigator.push<UploadMetadata>(
    context,
    MaterialPageRoute(builder: (_) => ReceiptReviewScreen(receipt: prepared)),
  );
  if (metadata == null || !context.mounted || scope.read(sessionProvider).value?.active?.id != account) return;
  final file = UploadFile(prepared.fileName, () async => prepared.bytes);
  unawaited(scope.read(uploadControllerProvider.notifier).submit([file], metadata));
}

Future<PreparedReceipt?> _prepare(BuildContext context, ReceiptCode code) async {
  final l = context.l10n;
  switch (code) {
    case ReceiptUnsupported(:final preview):
      await _message(context, l.receiptsUnsupported, l.receiptsUnsupportedBody(preview));
      return null;
    case ReceiptRksv(:final receipt):
      try {
        final bytes = await buildRksvPdf(receipt);
        final stamp = receipt.dateTime;
        return PreparedReceipt(
          bytes: bytes,
          fileName: 'kassenbon-${formatReceiptDate(stamp).split('.').reversed.join('-')}.pdf',
          type: ReceiptFileType.pdf,
          title: l.receiptsTitleRksv(formatReceiptDate(stamp), formatCents(receipt.totalCents)),
          created: DateTime(stamp.year, stamp.month, stamp.day),
        );
      } catch (_) {
        if (context.mounted) showSnack(context, l.receiptsPdfFailed);
        return null;
      }
    case ReceiptLink(:final uri):
      return _downloadLink(context, uri);
  }
}

Future<PreparedReceipt?> _downloadLink(BuildContext context, Uri uri) async {
  final l = context.l10n;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l.receiptsConfirmTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.receiptsConfirmBody(uri.host)),
          if (uri.scheme == 'http') ...[
            const SizedBox(height: 8),
            Text(l.receiptsInsecure, style: TextStyle(color: ctx.colors.error)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.actionCancel)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.receiptsDownload)),
      ],
    ),
  );
  if (ok != true || !context.mounted) return null;

  final cancel = CancelToken();
  final progress = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          spacing: 16,
          children: [
            const CircularProgressIndicator.adaptive(),
            Expanded(child: Text(l.receiptsDownloading)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancel.cancel();
              Navigator.pop(ctx);
            },
            child: Text(l.actionCancel),
          ),
        ],
      ),
    ),
  );
  ReceiptFile? file;
  ReceiptDownloadException? failure;
  try {
    file = await downloadReceipt(uri, cancelToken: cancel);
  } on ReceiptDownloadException catch (e) {
    failure = e;
  }
  if (!context.mounted) return null;
  if (!cancel.isCancelled) Navigator.of(context, rootNavigator: true).pop();
  await progress;
  if (failure != null) {
    if (failure.error != ReceiptDownloadError.cancelled && context.mounted) {
      await _downloadFailed(context, uri, failure);
    }
    return null;
  }
  final bytes = file!;
  final now = DateTime.now();
  final today = formatReceiptDate(now);
  return PreparedReceipt(
    bytes: bytes.bytes,
    fileName: 'kassenbon-${_safe(uri.host)}-${now.millisecondsSinceEpoch ~/ 1000}.${bytes.type.extension}',
    type: bytes.type,
    title: l.receiptsTitleLink(uri.host, today),
    created: DateTime(now.year, now.month, now.day),
  );
}

String _safe(String host) => host.replaceAll(RegExp(r'[^A-Za-z0-9.-]'), '_');

Future<void> _downloadFailed(BuildContext context, Uri uri, ReceiptDownloadException e) {
  final l = context.l10n;
  final text = switch (e.error) {
    ReceiptDownloadError.status => l.receiptsErrorStatus(e.statusCode ?? 0),
    ReceiptDownloadError.tooLarge => l.receiptsErrorTooLarge,
    ReceiptDownloadError.unsupported => l.receiptsErrorUnsupported,
    ReceiptDownloadError.timeout => l.receiptsErrorTimeout,
    _ => l.receiptsErrorNetwork,
  };
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l.receiptsConfirmTitle),
      scrollable: true,
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.actionClose)),
        FilledButton(
          onPressed: () async {
            Navigator.pop(ctx);
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          },
          child: Text(l.receiptsOpenBrowser),
        ),
      ],
    ),
  );
}

Future<void> _message(BuildContext context, String title, String body) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: Text(title),
    scrollable: true,
    content: Text(body),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.l10n.actionClose))],
  ),
);

/// Full-screen QR scanner; pops with the raw value of the first code.
class ReceiptScanPage extends StatefulWidget {
  const ReceiptScanPage({super.key});
  @override
  State<ReceiptScanPage> createState() => _ReceiptScanPageState();
}

class _ReceiptScanPageState extends State<ReceiptScanPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.receiptsScan)),
    body: MobileScanner(
      errorBuilder: (context, _) => EmptyState(icon: Icons.no_photography_outlined, title: context.l10n.receiptsCamera),
      onDetect: (capture) {
        final raw = capture.barcodes.where((b) => b.format == BarcodeFormat.qrCode).firstOrNull?.rawValue;
        if (_handled || raw == null || !mounted) return;
        _handled = true;
        Navigator.pop(context, raw);
      },
    ),
  );
}

/// Metadata review before the receipt goes into the upload queue.
class ReceiptReviewScreen extends ConsumerStatefulWidget {
  const ReceiptReviewScreen({super.key, required this.receipt});
  final PreparedReceipt receipt;

  @override
  ConsumerState<ReceiptReviewScreen> createState() => _ReceiptReviewScreenState();
}

class _ReceiptReviewScreenState extends ConsumerState<ReceiptReviewScreen> {
  late final _title = TextEditingController(text: widget.receipt.title);
  late DateTime? _created = widget.receipt.created;
  late Set<int> _tags = {...ref.read(receiptDefaultsProvider).tags};
  late int? _correspondent = ref.read(receiptDefaultsProvider).correspondent;
  late int? _type = ref.read(receiptDefaultsProvider).documentType;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Map<int, Label> _labels(LabelKind kind) => {
    for (final label in ref.watch(labelsProvider(kind)).value?.data ?? const <Label>[]) label.id: label,
  };

  void _save() {
    // Defaults may refer to labels that were deleted on the server since.
    final tags = _labels(LabelKind.tag);
    final correspondents = _labels(LabelKind.correspondent);
    final types = _labels(LabelKind.documentType);
    final title = _title.text.trim();
    Navigator.pop(
      context,
      UploadMetadata(
        title: title.isEmpty ? null : title,
        created: _created,
        correspondent: correspondents.isEmpty || correspondents.containsKey(_correspondent) ? _correspondent : null,
        documentType: types.isEmpty || types.containsKey(_type) ? _type : null,
        tags: [
          for (final id in _tags)
            if (tags.isEmpty || tags.containsKey(id)) id,
        ],
      ),
    );
  }

  Widget _row(BuildContext context, LabelKind kind, IconData icon, Set<int> selected, ValueChanged<Set<int>> set) {
    final labels = _labels(kind);
    final multi = kind == LabelKind.tag;
    return ListTile(
      leading: Icon(icon),
      title: Text(kind.title(context)),
      subtitle: Text(
        selectedNames(
          labels,
          labels.isEmpty ? selected : selected.where(labels.containsKey).toSet(),
          context.l10n.uploadAutomatic,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final result = await pickItems(
          context,
          kind.title(context),
          labelNames(labels),
          initial: selected,
          multi: multi,
          clearable: !multi,
        );
        if (result != null && mounted) setState(() => set(result));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final r = widget.receipt;
    return Scaffold(
      appBar: AppBar(title: Text(l.receiptsReview)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              _Preview(receipt: r),
              TextField(
                controller: _title,
                decoration: InputDecoration(labelText: l.uploadTitle),
              ),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.calendar_today_outlined),
                      title: Text(l.uploadCreated),
                      subtitle: _created == null
                          ? null
                          : Text(MaterialLocalizations.of(context).formatMediumDate(_created!)),
                      trailing: _created == null
                          ? const Icon(Icons.chevron_right)
                          : IconButton(
                              tooltip: l.actionReset,
                              icon: const Icon(Icons.clear),
                              onPressed: () => setState(() => _created = null),
                            ),
                      onTap: () async {
                        final date = await pickDate(context, _created);
                        if (date != null && mounted) setState(() => _created = date);
                      },
                    ),
                    _row(context, LabelKind.tag, Icons.sell_outlined, _tags, (v) => _tags = v),
                    _row(context, LabelKind.correspondent, Icons.person_outline, {
                      ?_correspondent,
                    }, (v) => _correspondent = v.firstOrNull),
                    _row(context, LabelKind.documentType, Icons.description_outlined, {
                      ?_type,
                    }, (v) => _type = v.firstOrNull),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: Text(l.uploadSend),
          ),
        ),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.receipt});
  final PreparedReceipt receipt;

  @override
  Widget build(BuildContext context) {
    final kb = receipt.bytes.length / 1024;
    final size = kb >= 1024 ? '${(kb / 1024).toStringAsFixed(1)} MB' : '${kb.ceil()} KB';
    final type = receipt.type.extension.toUpperCase();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (receipt.type.isImage && receipt.type != ReceiptFileType.heic)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: Image.memory(
                receipt.bytes,
                width: double.infinity,
                fit: BoxFit.cover,
                cacheWidth: 800,
                errorBuilder: (_, _, _) =>
                    const Padding(padding: EdgeInsets.all(24), child: Icon(Icons.image_outlined, size: 48)),
              ),
            ),
          ListTile(
            leading: Icon(receipt.type.isImage ? Icons.image_outlined : Icons.picture_as_pdf_outlined),
            title: Text(receipt.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(context.l10n.receiptsFileInfo(type, size)),
          ),
        ],
      ),
    );
  }
}
