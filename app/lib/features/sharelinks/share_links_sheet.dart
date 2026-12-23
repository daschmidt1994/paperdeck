import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/accounts/session.dart';
import '../../core/api/api_exception.dart';
import '../../core/api/models.dart';
import '../../core/widgets/common.dart';
import 'share_links.dart';

Future<void> showShareLinks(BuildContext context, Document document) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  enableDrag: false,
  showDragHandle: false,
  builder: (_) => FractionallySizedBox(
    heightFactor: 0.85,
    child: ScaffoldMessenger(child: _ShareLinksSheet(document: document)),
  ),
);

/// Paperless may return a plain-text 403 even for users allowed to open the document.
Object _linkError(Object error) {
  if (error is ApiException && error.kind == ApiErrorKind.forbidden && error.firstMessage != null) {
    return ApiException(ApiErrorKind.unknown, message: error.firstMessage);
  }
  return error;
}

class _ShareLinksSheet extends ConsumerStatefulWidget {
  const _ShareLinksSheet({required this.document});
  final Document document;

  @override
  ConsumerState<_ShareLinksSheet> createState() => _ShareLinksSheetState();
}

class _ShareLinksSheetState extends ConsumerState<_ShareLinksSheet> {
  late final client = ref.read(clientProvider);
  final scroll = ScrollController();
  AsyncValue<List<ShareLink>> links = const AsyncLoading();
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      if (links.hasError) links = const AsyncLoading();
    });
    final result = await AsyncValue.guard(() async {
      try {
        return await client.shareLinks(widget.document.id);
      } catch (e) {
        throw _linkError(e);
      }
    });
    if (!mounted) return;
    setState(() {
      links = result;
      busy = false;
    });
  }

  Future<void> copy(ShareLink link) async {
    try {
      await Clipboard.setData(ClipboardData(text: shareUrl(client.baseUrl, link.slug)));
      if (mounted) showSnack(context, context.l10n.shareLinksCopied);
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> share(BuildContext anchor, ShareLink link) async {
    try {
      final box = anchor.findRenderObject()! as RenderBox;
      await SharePlus.instance.share(
        ShareParams(
          text: shareUrl(client.baseUrl, link.slug),
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    }
  }

  Future<void> mutate(Future<void> Function() action) async {
    if (busy || ref.read(clientProvider) != client) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showErrorSnack(context, _linkError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> create() async {
    final choice = await showDialog<_Choice>(
      context: context,
      builder: (_) => _CreateDialog(hasArchive: widget.document.hasArchive),
    );
    if (!mounted || choice == null) return;
    await mutate(() async {
      final link = await client.createShareLink(
        widget.document.id,
        expiration: choice.expiry.from(DateTime.now()),
        fileVersion: choice.version,
      );
      if (!mounted) return;
      setState(() => links = AsyncData([link, ...links.requireValue]));
      if (scroll.hasClients) scroll.jumpTo(0);
      await copy(link);
    });
  }

  Future<void> delete(ShareLink link) async {
    final l = context.l10n;
    final confirm = await confirmDialog(
      context,
      title: l.shareLinksConfirm,
      message: l.shareLinksRevoke,
      confirmLabel: l.actionDelete,
      destructive: true,
    );
    if (!mounted || !confirm) return;
    await mutate(() async {
      await client.deleteShareLink(link.id);
      if (mounted) setState(() => links = AsyncData(links.requireValue.where((item) => item.id != link.id).toList()));
    });
  }

  Widget linkCard(ShareLink link) {
    final l = context.l10n;
    final format = DateFormat.yMd(Localizations.localeOf(context).toString()).add_Hm();
    final expiration = link.expiration;
    final expired = expiration != null && !expiration.isAfter(DateTime.now());
    final version = switch (link.fileVersion) {
      ShareFileVersion.archive => l.docsArchive,
      ShareFileVersion.original => l.docsOriginal,
      null => l.unknownValue,
    };
    return Card(
      key: ValueKey(link.id),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(version, style: context.text.titleMedium),
            Text(l.shareLinksCreated(format.format(link.created))),
            Text(
              expired
                  ? l.shareLinksExpired
                  : expiration == null
                  ? l.shareLinksUnlimited
                  : l.shareLinksExpires(format.format(expiration)),
              style: TextStyle(color: expired ? context.colors.error : context.colors.onSurfaceVariant),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: l.shareLinksCopy,
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: () => copy(link),
                ),
                Builder(
                  builder: (anchor) => IconButton(
                    tooltip: l.actionShare,
                    icon: const Icon(Icons.share_outlined),
                    onPressed: () => share(anchor, link),
                  ),
                ),
                IconButton(
                  tooltip: l.actionDelete,
                  icon: Icon(Icons.delete_outline, color: context.colors.error),
                  onPressed: busy ? null : () => delete(link),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PopScope(
      canPop: !busy || links.isLoading,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton.icon(
              onPressed: busy || !links.hasValue ? null : create,
              icon: const Icon(Icons.add_link),
              label: Text(l.shareLinksCreate),
            ),
          ),
        ),
        body: SafeArea(
          bottom: false,
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                leading: const IconTile(icon: Icons.link),
                title: Text(l.shareLinksTitle, style: context.text.titleLarge),
                trailing: IconButton(
                  tooltip: l.actionClose,
                  icon: const Icon(Icons.close),
                  onPressed: busy && !links.isLoading ? null : () => Navigator.pop(context),
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: load,
                  child: ListView(
                    controller: scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline, color: context.colors.primary),
                            const SizedBox(width: 12),
                            Expanded(child: Text(l.shareLinksWarning)),
                          ],
                        ),
                      ),
                      AsyncView(
                        value: links,
                        onRetry: load,
                        data: (items) => items.isEmpty
                            ? EmptyState(icon: Icons.link_off, title: l.shareLinksEmpty)
                            : Column(
                                spacing: 10,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: items.map(linkCard).toList(),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              if (busy && !links.isLoading) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _Choice = ({LinkExpiry expiry, ShareFileVersion version});

class _CreateDialog extends StatefulWidget {
  const _CreateDialog({required this.hasArchive});
  final bool hasArchive;

  @override
  State<_CreateDialog> createState() => _CreateDialogState();
}

class _CreateDialogState extends State<_CreateDialog> {
  LinkExpiry expiry = LinkExpiry.week;
  late ShareFileVersion version = widget.hasArchive ? ShareFileVersion.archive : ShareFileVersion.original;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l.shareLinksCreate),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SectionHeader(l.shareLinksExpiry),
          RadioGroup<LinkExpiry>(
            groupValue: expiry,
            onChanged: (v) => setState(() => expiry = v!),
            child: Column(
              children: [
                for (final option in LinkExpiry.values)
                  RadioListTile<LinkExpiry>(
                    value: option,
                    title: Text(option.days == null ? l.shareLinksNever : l.shareLinksDays(option.days!)),
                  ),
              ],
            ),
          ),
          SectionHeader(l.shareLinksVersion),
          RadioGroup<ShareFileVersion>(
            groupValue: version,
            onChanged: (v) => setState(() => version = v!),
            child: Column(
              children: [
                if (widget.hasArchive)
                  RadioListTile<ShareFileVersion>(value: ShareFileVersion.archive, title: Text(l.docsArchive)),
                RadioListTile<ShareFileVersion>(value: ShareFileVersion.original, title: Text(l.docsOriginal)),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.actionCancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, (expiry: expiry, version: version)),
          child: Text(l.actionCreate),
        ),
      ],
    );
  }
}
