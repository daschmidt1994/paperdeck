import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/widgets/common.dart';
import 'update_service.dart';

/// Dismissible card at the top of the dashboard; empty when no (undismissed) update is known.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(updateBannerProvider);
    final l = context.l10n;
    final c = context.colors;
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      alignment: Alignment.topCenter,
      child: release == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                color: c.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
                  child: Row(
                    children: [
                      Icon(Icons.system_update, color: c.onPrimaryContainer),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l.updateAvailableTitle('${release.version}'),
                              style: context.text.titleSmall?.copyWith(color: c.onPrimaryContainer),
                            ),
                            Text(
                              l.updateAvailableHint,
                              style: context.text.bodySmall?.copyWith(color: c.onPrimaryContainer),
                            ),
                          ],
                        ),
                      ),
                      TextButton(onPressed: () => context.push(Routes.update), child: Text(l.updateView)),
                      IconButton(
                        tooltip: l.updateDismiss,
                        icon: Icon(Icons.close, color: c.onPrimaryContainer),
                        onPressed: () => ref.read(updateControllerProvider.notifier).dismiss(release),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
