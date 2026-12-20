import 'dart:async';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/accounts/session.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../receipts/receipt_flow.dart';
import 'add_document_review.dart';
import 'upload_controller.dart';
import 'upload_form.dart';
import 'upload_queue.dart';

enum _Source { scanner, picker, receipt }

Future<void> showAddDocumentSheet(BuildContext context) async {
  final l = context.l10n;
  final source = await showModalBottomSheet<_Source>(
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
              onTap: () => Navigator.pop(sheet, _Source.scanner),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const IconTile(icon: Icons.upload_file_outlined),
              title: Text(l.uploadFile),
              subtitle: Text(l.uploadFileHint),
              onTap: () => Navigator.pop(sheet, _Source.picker),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const IconTile(icon: Icons.receipt_long),
              title: Text(l.receiptsRow),
              subtitle: Text(l.receiptsRowHint),
              onTap: () => Navigator.pop(sheet, _Source.receipt),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
  if (source == null || !context.mounted) return;
  if (source == _Source.receipt) return startReceiptFlow(context);
  final scope = ProviderScope.containerOf(context, listen: false);
  final account = scope.read(activeAccountProvider).id;
  final settings = scope.read(appSettingsProvider);
  final List<UploadFile> files;
  if (source == _Source.scanner) {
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
  if (!context.mounted || files.isEmpty || scope.read(sessionProvider).value?.active?.id != account) return;
  UploadMetadata? metadata = const UploadMetadata();
  if (settings.uploadOpenEditor) {
    metadata = await Navigator.push<UploadMetadata>(
      context,
      MaterialPageRoute(builder: (_) => UploadForm(files: files)),
    );
  }
  if (metadata == null || !context.mounted || scope.read(sessionProvider).value?.active?.id != account) return;
  unawaited(scope.read(uploadControllerProvider.notifier).submit(files, metadata));
}
