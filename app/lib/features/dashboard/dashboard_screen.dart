import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../../core/api/document_query.dart';
import '../../core/api/models.dart';
import '../../core/data/document_filter.dart';
import '../../core/data/repository.dart';
import '../../core/storage/app_settings.dart';
import '../../core/widgets/common.dart';
import '../updates/update_banner.dart';

/// Saved-view counts are fetched per view with the same filter the document list uses.
final savedViewCountProvider = FutureProvider.family<int, int>((ref, viewId) async {
  final views = await ref.watch(savedViewsProvider.future);
  final view = views.data.firstWhere((v) => v.id == viewId);
  return ref.watch(clientProvider).countDocuments(DocumentQuery.fromSavedView(view));
});

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  void _openDocuments(BuildContext context, WidgetRef ref, DocumentQuery query) {
    ref.read(documentQueryProvider.notifier).set(query);
    StatefulNavigationShell.maybeOf(context)?.goBranch(1);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(statisticsProvider);
    final lookup = ref.watch(lookupProvider);
    final views = ref.watch(savedViewsProvider);
    final settings = ref.watch(appSettingsProvider);
    final base = DocumentQuery(sortField: settings.sortField, sortReverse: settings.sortReverse);
    final l = context.l10n;

    Future<void> refresh() async {
      invalidateMetadata(ref.invalidate);
      await ref.read(statisticsProvider.future);
    }

    return RefreshIndicator(
      onRefresh: refresh,
      child: AsyncView(
        value: stats,
        onRetry: refresh,
        data: (s) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            const UpdateBanner(),
            if (s.fromCache) ...[
              ClipRRect(borderRadius: BorderRadius.circular(12), child: OfflineBanner(updatedAt: s.updatedAt)),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    icon: Icons.description_outlined,
                    label: l.homeDocuments,
                    value: s.data.documentsTotal,
                    onTap: () => _openDocuments(context, ref, base),
                  ),
                ),
                if (settings.showDashboardInbox && s.data.documentsInbox != null) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: _StatTile(
                      icon: Icons.inbox_outlined,
                      label: l.homeInbox,
                      value: s.data.documentsInbox!,
                      highlight: s.data.documentsInbox! > 0,
                      onTap: () => StatefulNavigationShell.maybeOf(context)?.goBranch(3),
                    ),
                  ),
                ],
              ],
            ),
            if (settings.showDashboardTypes) ...[
              const SizedBox(height: 16),
              _CountListCard(
                icon: Icons.category_outlined,
                title: l.homeDocumentTypes,
                emptyText: l.homeNoTypes,
                items: switch (lookup) {
                  AsyncData(:final value) =>
                    (value.documentTypes.values.where((t) => t.documentCount > 0).toList()
                          ..sort((a, b) => b.documentCount.compareTo(a.documentCount)))
                        .map(
                          (t) => _CountItem(
                            t.name,
                            AsyncData(t.documentCount),
                            () => _openDocuments(context, ref, base.copyWith(documentTypeIds: {t.id})),
                          ),
                        )
                        .toList(),
                  _ => null,
                },
                maxItems: 6,
                onShowAll: () => context.go(Routes.labels),
              ),
            ],
            if (settings.showDashboardViews) ...[
              const SizedBox(height: 16),
              _CountListCard(
                icon: Icons.bookmarks_outlined,
                title: l.homeSavedViews,
                emptyText: l.homeNoSavedViews,
                items: switch (views) {
                  AsyncData(:final value) =>
                    value.data
                        .map(
                          (v) => _CountItem(
                            v.name,
                            ref.watch(savedViewCountProvider(v.id)),
                            () => _openDocuments(context, ref, DocumentQuery.fromSavedView(v)),
                          ),
                        )
                        .toList(),
                  _ => null,
                },
              ),
            ],
            if (settings.showDashboardStorage && s.data.fileTypes.isNotEmpty) ...[
              const SizedBox(height: 16),
              _FileTypesCard(stats: s.data),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final int value;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat.decimalPattern(Localizations.localeOf(context).toString());
    final bg = highlight ? context.colors.primaryContainer : null;
    final fg = highlight ? context.colors.onPrimaryContainer : context.colors.onSurface;
    return Card(
      color: bg,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 20, color: highlight ? fg : context.colors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(label, style: context.text.titleSmall?.copyWith(color: fg), overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: value.toDouble()),
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                builder: (context, v, _) => Text(
                  fmt.format(v.round()),
                  style: context.text.displaySmall?.copyWith(color: fg, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CountItem {
  const _CountItem(this.name, this.count, this.onTap);
  final String name;
  final AsyncValue<int> count;
  final VoidCallback onTap;
}

class _CountListCard extends StatelessWidget {
  const _CountListCard({
    required this.icon,
    required this.title,
    required this.items,
    required this.emptyText,
    this.maxItems,
    this.onShowAll,
  });

  final IconData icon;
  final String title;
  final List<_CountItem>? items;
  final String emptyText;
  final int? maxItems;
  final VoidCallback? onShowAll;

  @override
  Widget build(BuildContext context) {
    final list = items;
    final shown = list == null ? null : (maxItems == null ? list : list.take(maxItems!).toList());
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  IconTile(icon: icon, size: 36),
                  const SizedBox(width: 12),
                  Expanded(child: Text(title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
                  if (onShowAll != null && list != null && maxItems != null && list.length > maxItems!)
                    TextButton(onPressed: onShowAll, child: Text(context.l10n.homeShowAll)),
                ],
              ),
            ),
            if (shown == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(emptyText, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
              )
            else
              for (final item in shown)
                ListTile(
                  title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: switch (item.count) {
                    AsyncData(:final value) => CountBadge(value),
                    AsyncError() => Icon(Icons.error_outline, color: context.colors.error, size: 20),
                    _ => const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  },
                  onTap: item.onTap,
                ),
          ],
        ),
      ),
    );
  }
}

class _FileTypesCard extends StatelessWidget {
  const _FileTypesCard({required this.stats});

  final Statistics stats;

  @override
  Widget build(BuildContext context) {
    final total = stats.fileTypes.fold<int>(0, (a, b) => a + b.count);
    final fmt = NumberFormat.compact(locale: Localizations.localeOf(context).toString());
    final palette = [
      context.colors.primary,
      context.colors.tertiary,
      context.colors.secondary,
      context.colors.error,
      context.colors.outline,
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const IconTile(icon: Icons.pie_chart_outline, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(context.l10n.homeFileTypes, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                ),
                Text(
                  context.l10n.homeCharacters(fmt.format(stats.characterCount)),
                  style: context.text.labelMedium?.copyWith(color: context.colors.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    for (var i = 0; i < stats.fileTypes.length; i++)
                      Expanded(
                        flex: (stats.fileTypes[i].count * 1000 ~/ (total == 0 ? 1 : total)).clamp(1, 1000),
                        child: ColoredBox(color: palette[i % palette.length]),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                for (var i = 0; i < stats.fileTypes.length; i++)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: palette[i % palette.length], shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${_mimeLabel(stats.fileTypes[i].mimeType)} · ${stats.fileTypes[i].count}',
                        style: context.text.labelMedium,
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _mimeLabel(String mime) => switch (mime) {
    'application/pdf' => 'PDF',
    'text/plain' => 'Text',
    'image/jpeg' => 'JPEG',
    'image/png' => 'PNG',
    'image/tiff' => 'TIFF',
    'message/rfc822' => 'E-Mail',
    _ => mime.split('/').last.toUpperCase(),
  };
}
