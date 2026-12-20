import 'package:flutter/material.dart' hide Scaffold, AppBar, TextButton, CircularProgressIndicator, RefreshIndicator, CheckboxListTile, Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/paperless_client.dart';
import '../../core/accounts/session.dart';
import '../../core/storage/cache_db.dart';
import '../../core/widgets/common.dart';
import '../../l10n/gen/app_localizations.dart';
import '../sync/sync_service.dart';

/// Screen for managing deleted documents (trash).
/// GET /api/trash/ paginated, restore selected, delete permanently or empty all.
class TrashScreen extends ConsumerStatefulWidget {
  const TrashScreen({super.key, this.accountId});

  final String? accountId;

  @override
  ConsumerState<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends ConsumerState<TrashScreen> {
  bool _loading = true;
  List<dynamic> _trashDocs = [];
  int _totalPages = 1;
  int _currentPage = 1;
  final Set<int> _selected = {};

  @override
  void initState() {
    super.initState();
    _loadTrash();
  }

  Future<void> _loadTrash() async {
    setState(() => _loading = true);
    try {
      final client = ref.read(clientProvider);
      final result = await client.trash(page: _currentPage);
      setState(() {
        _trashDocs = result.results;
        _totalPages = result.count > 0 ? ((result.count - 1) ~/ 50) + 1 : 1;
      });
    } catch (e) {
      setState(() => _loading = false);
      showErrorSnack(context, e);
    }
  }

  Future<void> _restoreSelected() async {
    if (_selected.isEmpty) return;
    final confirmed = await confirmDialog(
      context,
      title: context.l10n.settingsTrashRestoreConfirm(_selected.length.toString()),
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    try {
      final client = ref.read(clientProvider);
      await client.trashAction('restore', documents: _selected.toList());
      _selected.clear();
      await _loadTrash();
      // Trigger a sync to update cache
      final sync = ref.read(syncServiceProvider);
      sync.syncNow(ref);
      if (mounted) showSnack(context, context.l10n.syncComplete);
    } catch (e) {
      showErrorSnack(context, e);
    }
  }

  Future<void> _emptyTrash() async {
    final confirmed = await confirmDialog(
      context,
      title: context.l10n.settingsTrashEmptyConfirm,
      message: context.l10n.settingsTrashEmptyConfirmMessage,
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    try {
      final client = ref.read(clientProvider);
      await client.trashAction('empty');
      _selected.clear();
      await _loadTrash();
      final sync = ref.read(syncServiceProvider);
      sync.syncNow(ref);
      if (mounted) showSnack(context, context.l10n.syncComplete);
    } catch (e) {
      showErrorSnack(context, e);
    }
  }

  void _toggleSelect(int docId) {
    setState(() {
      if (_selected.contains(docId)) {
        _selected.remove(docId);
      } else {
        _selected.add(docId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.settingsTrash),
        actions: [
          if (_selected.isNotEmpty)
            TextButton.icon(
              onPressed: _restoreSelected,
              icon: const Icon(Icons.restore),
              label: Text('${l.actionDelete} (${_selected.length})'),
            ),
          TextButton.icon(
            onPressed: _emptyTrash,
            icon: const Icon(Icons.delete_outline),
            label: Text(l.settingsTrashEmptyConfirm),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _trashDocs.isEmpty
              ? EmptyState(
                  icon: Icons.delete_outline,
                  title: l.settingsTrash,
                  message: 'No deleted documents found.',
                )
              : RefreshIndicator(
                  onRefresh: _loadTrash,
                  child: ListView.builder(
                    itemCount: _trashDocs.length,
                    itemBuilder: (context, index) {
                      final doc = _trashDocs[index];
                      final docId = doc['id'] as int? ?? 0;
                      final title = doc['title'] as String? ?? '';
                      return CheckboxListTile(
                        value: _selected.contains(docId),
                        onChanged: (_) => _toggleSelect(docId),
                        title: Text(title),
                        subtitle: Text(
                          doc['added'] != null
                              ? DateFormat.yMd().format(DateTime.parse(doc['added'] as String))
                              : '',
                        ),
                        secondary: const Icon(Icons.delete_outline),
                      );
                    },
                  ),
                ),
    );
  }
}
