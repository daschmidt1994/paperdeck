import 'dart:async';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../documents_provider/kept_scans.dart';
import '../receipts/receipt_flow.dart';
import 'add_document_review.dart';
import 'upload_controller.dart';
import 'upload_form.dart';
import 'upload_queue.dart';

enum AddSource { scanner, picker, receipt }

Future<void> showAddDocumentSheet(BuildContext context) async {
  final l = context.l10n;
  final source = await showModalBottomSheet<AddSource>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(l.actionAdd, style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const IconTile(icon: Icons.document_scanner_outlined),
              title: Text(l.uploadScanner),
              subtitle: Text(l.uploadScanHint),
              onTap: () => Navigator.pop(sheet, AddSource.scanner),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const IconTile(icon: Icons.upload_file_outlined),
              title: Text(l.uploadFile),
              subtitle: Text(l.uploadFileHint),
              onTap: () => Navigator.pop(sheet, AddSource.picker),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const IconTile(icon: Icons.receipt_long),
              title: Text(l.receiptsRow),
              subtitle: Text(l.receiptsRowHint),
              onTap: () => Navigator.pop(sheet, AddSource.receipt),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
  if (source == null || !context.mounted) return;
  return addDocumentFrom(context, source);
}

/// Runs the add-document flow for one source (also started directly by the home-screen widget).
Future<void> addDocumentFrom(BuildContext context, AddSource source) async {
  final l = context.l10n;
  if (source == AddSource.receipt) return startReceiptFlow(context);
  final scope = ProviderScope.containerOf(context, listen: false);
  final account = scope.read(activeAccountProvider).id;
  final settings = scope.read(appSettingsProvider);
  final List<UploadFile> files;
  if (source == AddSource.scanner) {
    try {
      final pages = await scanPages(context);
      if (!context.mounted || pages.isEmpty) return;
      files =
          await Navigator.push<List<UploadFile>>(
            context,
            MaterialPageRoute(
              builder: (_) => ScanReview(
                pages: pages,
                asPdf: settings.scanAsPdf,
                mode: settings.scanMode,
                trim: settings.scanTrimBorders,
              ),
            ),
          ) ??
          [];
    } finally {
      try {
        await CunningDocumentScanner.cleanCache();
      } catch (_) {
        // Native caches may already have been reclaimed.
      }
    }
  } else {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      files = [for (final file in picked) UploadFile(file.name, file.readAsBytes)];
    } catch (_) {
      if (context.mounted) showSnack(context, l.uploadFileError);
      return;
    }
  }
  if (!context.mounted) return;
  await uploadFilesFrom(context, files, account: account, scanned: source == AddSource.scanner);
}

/// Last step of every add flow (picker, scanner, files shared from other apps): optional metadata editor, then
/// the upload queue. [account] is the account the files were picked for; nothing is uploaded if the user switched
/// accounts in between. Completes when the upload has been started, or right away when it was abandoned.
/// [scanned] files are also offered in Android's file picker for a while.
/// [onSubmitted] runs after every file has been read (sent or queued); [onAbandoned] when nothing will be uploaded.
Future<void> uploadFilesFrom(
  BuildContext context,
  List<UploadFile> files, {
  String? account,
  bool scanned = false,
  VoidCallback? onSubmitted,
  VoidCallback? onAbandoned,
}) async {
  final scope = ProviderScope.containerOf(context, listen: false);
  final settings = scope.read(appSettingsProvider);
  final owner = account ?? scope.read(activeAccountProvider).id;
  bool stillActive() => scope.read(sessionProvider).value?.active?.id == owner;
  if (!context.mounted || files.isEmpty || !stillActive()) return onAbandoned?.call();
  UploadMetadata? metadata = const UploadMetadata();
  if (settings.uploadOpenEditor) {
    metadata = await Navigator.push<UploadMetadata>(
      context,
      MaterialPageRoute(builder: (_) => UploadForm(files: files)),
    );
  }
  if (metadata == null || !context.mounted || !stillActive()) return onAbandoned?.call();
  if (scanned) unawaited(scope.read(keepScansProvider)(files, title: metadata.title));
  final submitted = scope.read(uploadControllerProvider.notifier).submit(files, metadata);
  unawaited(submitted.whenComplete(() => onSubmitted?.call()));
}
