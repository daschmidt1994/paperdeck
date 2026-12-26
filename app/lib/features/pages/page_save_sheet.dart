import 'package:material_ui/material_ui.dart';

import '../../core/widgets/common.dart';
import 'page_edit_model.dart';

class PageSaveOptions {
  const PageSaveOptions({required this.updateDocument, required this.deleteOriginal, required this.includeMetadata});
  final bool updateDocument;
  final bool deleteOriginal;
  final bool includeMetadata;
}

/// Human readable list of the pending changes.
String summarizeEdit(BuildContext context, PageEdit edit) {
  final l = context.l10n;
  return [
    if (edit.rotatedCount > 0) l.pagesSummaryRotated(edit.rotatedCount),
    if (edit.deletedCount > 0) l.pagesSummaryDeleted(edit.deletedCount),
    if (edit.reordered) l.pagesSummaryReordered,
    if (edit.documentCount > 1) l.pagesSummarySplit(edit.documentCount),
  ].join(', ');
}

class PageSaveSheet extends StatefulWidget {
  const PageSaveSheet({super.key, required this.edit, required this.createsVersion});
  final PageEdit edit;

  /// API 10 stores a replaced document as a new version; older servers overwrite the file.
  final bool createsVersion;

  @override
  State<PageSaveSheet> createState() => _PageSaveSheetState();
}

class _PageSaveSheetState extends State<PageSaveSheet> {
  late bool replace = !split;
  bool deleteOriginal = false;
  bool includeMetadata = true;

  bool get split => widget.edit.documentCount > 1;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(l.pagesSaveTitle),
            if (!split)
              RadioGroup<bool>(
                groupValue: replace,
                onChanged: (v) => setState(() => replace = v ?? replace),
                child: Column(
                  children: [
                    RadioListTile(
                      value: true,
                      title: Text(l.pagesReplace),
                      subtitle: Text(widget.createsVersion ? l.pagesReplaceVersion : l.pagesReplaceOverwrite),
                    ),
                    RadioListTile(value: false, title: Text(l.pagesSaveNew)),
                  ],
                ),
              )
            else
              ListTile(title: Text(l.pagesSummarySplit(widget.edit.documentCount))),
            if (!replace) ...[
              SwitchListTile(
                title: Text(l.pagesKeepMetadata),
                subtitle: Text(l.pagesKeepMetadataHint),
                value: includeMetadata,
                onChanged: (v) => setState(() => includeMetadata = v),
              ),
              SwitchListTile(
                title: Text(l.pagesDeleteOriginal),
                value: deleteOriginal,
                onChanged: (v) => setState(() => deleteOriginal = v),
              ),
            ],
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  PageSaveOptions(
                    updateDocument: replace,
                    deleteOriginal: !replace && deleteOriginal,
                    includeMetadata: replace || includeMetadata,
                  ),
                ),
                child: Text(l.pagesContinue),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
