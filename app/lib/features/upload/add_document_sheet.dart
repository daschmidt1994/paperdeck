// Add document bottom sheet: Scanner and Datei hochladen (memo/letter/receipt are out of scope).
//
// The sheet is shown from the shell's add button. It offers two rows:
// 1. Scanner – opens the cunning_document_scanner, shows a review screen with
//    thumbnails (reorder, delete, rotate, add more), then continues to the upload form.
// 2. Datei hochladen – opens file_picker for multiple files, then continues to the upload form.

import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/widgets/common.dart';
import 'add_document_review.dart';
import 'upload_form.dart';

/// Shows the "Add document" bottom sheet. Returns the list of files that were
/// selected (for scanning or picking) so the caller can navigate to the upload form.
Future<List<_UploadSource>> showAddDocumentSheet(BuildContext context) async {
  final sheet = await showModalBottomSheet<List<_UploadSource>>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => const _AddDocumentSheet(),
  );
  return sheet ?? const [];
}

/// A source of files to upload: either scanned pages or picked files.
enum _UploadSourceType { scanner, picker }

class _UploadSource {
  _UploadSource._({
    required this.type,
    required this.paths,
    required this.metadata,
  });

  final _UploadSourceType type;
  final List<String> paths; // absolute file paths
  final Map<String, dynamic> metadata;

  factory _UploadSource.scanner(List<String> paths, Map<String, dynamic> metadata) =>
      _UploadSource._(type: _UploadSourceType.scanner, paths: paths, metadata: metadata);

  factory _UploadSource.picker(List<String> paths, Map<String, dynamic> metadata) =>
      _UploadSource._(type: _UploadSourceType.picker, paths: paths, metadata: metadata);

  bool get isScanner => type == _UploadSourceType.scanner;
}

class _AddDocumentSheet extends StatelessWidget {
  const _AddDocumentSheet();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = context.colors;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle
            Container(
              width: 40,
              height: 5,
              margin: const EdgeInsets.only(top: 8, bottom: 16),
              decoration: BoxDecoration(
                color: colors.onSurfaceVariant.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Text(
              l.addDocumentTitle,
              style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            // Scanner row
            ListTile(
              leading: IconTile(icon: Icons.qr_code_scanner, size: 44),
              title: Text(l.scanner),
              subtitle: Text(l.scannerSubtitle),
              onTap: () async {
                Navigator.pop(context, <_UploadSource>[]);
                // Launch scanner
                try {
                  final result = await CunningDocumentScanner.scanDocuments(
                    noOfPages: 10,
                    scannerSource: ScannerSource.camera,
                    output: ScanOutput.images,
                    androidScannerMode: AndroidScannerMode.full,
                  );
                  if (result != null && result.images.isNotEmpty) {
                    // Copy scan images to app support dir
                    final supportDir = await _getSupportDir();
                    final scannedPaths = <String>[];
                    for (final path in result.images) {
                      final dest = p.join(supportDir.path, '${Uuid().v4()}.jpg');
                      await File(path).copy(dest);
                      scannedPaths.add(dest);
                    }
                    await CunningDocumentScanner.cleanCache();
                    Navigator.pop(context, [_UploadSource.scanner(scannedPaths, const {})]);
                  }
                } on CunningDocumentScannerException catch (e) {
                  if (e.code == 'permission_denied') {
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(content: Text('Camera permission denied')));
                  }
                }
              },
            ),
            const Divider(height: 1),
            // Upload file row
            ListTile(
              leading: IconTile(icon: Icons.upload_file_outlined, size: 44),
              title: Text(l.uploadFile),
              subtitle: Text(l.uploadFileSubtitle),
              onTap: () async {
                Navigator.pop(context, <_UploadSource>[]);
                try {
                  final picked = await FilePicker.pickFiles(
                    dialogTitle: 'Choose files',
                    type: FileType.any,
                    allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg', 'tiff', 'gif', 'webp', 'txt', 'eml', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'],
                  );
                  if (picked.isNotEmpty) {
                    final paths = <String>[];
                    for (final file in picked) {
                      final bytes = await file.readAsBytes();
                      final dest = p.join(
                        (await _getSupportDir()).path,
                        file.name,
                      );
                      await File(dest).writeAsBytes(bytes);
                      paths.add(dest);
                    }
                    Navigator.pop(context, [_UploadSource.picker(paths, const {})]);
                  }
                } catch (e) {
                  // User cancelled or error
                }
              },
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Future<Directory> _getSupportDir() async {
    final dir = await getApplicationSupportDirectory();
    final uploadDir = Directory(p.join(dir.path, 'paperdeck', 'upload'));
    if (!uploadDir.existsSync()) {
      await uploadDir.create(recursive: true);
    }
    return uploadDir;
  }
}
