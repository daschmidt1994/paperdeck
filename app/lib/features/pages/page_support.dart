import '../../core/api/models.dart';

/// First Paperless-ngx release whose `bulk_edit` offers the `edit_pdf` method. Releases 2.16–2.20 all report API
/// version 9, so servers below API 10 have to be gated on the server version.
const _minEditPdfVersion = (2, 18);

bool serverSupportsEditPdf(int apiVersion, String? serverVersion) {
  if (apiVersion >= 10) return true;
  final match = RegExp(r'^v?(\d+)\.(\d+)').firstMatch(serverVersion ?? '');
  if (match == null) return false;
  final major = int.parse(match[1]!);
  final minor = int.parse(match[2]!);
  return major > _minEditPdfVersion.$1 || (major == _minEditPdfVersion.$1 && minor >= _minEditPdfVersion.$2);
}

/// The server edits the original file, so only documents whose original is a PDF qualify.
bool canEditPages(Document doc, {required int apiVersion, String? serverVersion}) =>
    doc.userCanChange && doc.mimeType == 'application/pdf' && serverSupportsEditPdf(apiVersion, serverVersion);
