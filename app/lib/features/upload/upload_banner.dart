import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../core/api/api_exception.dart';
import '../../core/widgets/common.dart';
import 'upload_controller.dart';

/// Mounted alongside the root navigator for the lifetime of a logged-in session.
class UploadBanner extends ConsumerStatefulWidget {
  const UploadBanner({super.key});

  @override
  ConsumerState<UploadBanner> createState() => _UploadBannerState();
}

class _UploadBannerState extends ConsumerState<UploadBanner> with WidgetsBindingObserver {
  Timer? _timer;
  UploadStatus? _shown;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android may suppress network events while the app is in the background.
    if (state == AppLifecycleState.resumed) ref.read(uploadControllerProvider.notifier).retryPending();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uploads = ref.watch(uploadControllerProvider);
    final item =
        uploads.where((e) => e.phase == UploadPhase.sending).firstOrNull ??
        uploads.where((e) => !e.active).firstOrNull ??
        uploads.firstOrNull;
    final controller = ref.read(uploadControllerProvider.notifier);
    if (_shown != item) {
      _shown = item;
      _timer?.cancel();
      if (item != null && !item.active) {
        _timer = Timer(const Duration(seconds: 8), () => controller.dismiss(item.id));
      }
    }
    if (item == null) return const SizedBox.shrink();
    final l = context.l10n;
    final doc = item.documentId;
    final error = item.error;
    final message = switch (item.phase) {
      UploadPhase.sending => l.uploadSending,
      UploadPhase.processing => l.uploadProcessing,
      UploadPhase.queued => l.uploadQueued,
      UploadPhase.cancelled => l.uploadCancelled,
      UploadPhase.timedOut => l.uploadTimeout,
      UploadPhase.success => l.uploadComplete,
      UploadPhase.failed => switch (error) {
        String text when text.isNotEmpty => text,
        ApiException e => e.firstMessage ?? errorMessage(context, e),
        _ => l.uploadFailed,
      },
    };
    return Material(
      color: context.colors.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (item.active) LinearProgressIndicator(value: item.progress),
            Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.name, style: context.text.labelLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(
                        message,
                        style: context.text.bodySmall?.copyWith(
                          color: item.phase == UploadPhase.failed ? context.colors.error : null,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (item.phase != UploadPhase.sending)
                  TextButton(
                    onPressed: () {
                      final router = ref.read(routerProvider);
                      final route = doc == null ? Routes.tasks : Routes.document(doc);
                      if (router.state.uri.path != route) router.push(route);
                      if (!item.active) controller.dismiss(item.id);
                    },
                    child: Text(doc == null ? l.uploadTasks : l.uploadOpen),
                  ),
                // This banner is above the Navigator. Use semantic labels here because
                // tooltips require the Navigator's Overlay.
                if (item.phase == UploadPhase.sending)
                  IconButton(
                    onPressed: () => controller.cancel(item.id),
                    icon: Icon(Icons.close, semanticLabel: l.actionCancel),
                  )
                else if (!item.active)
                  IconButton(
                    onPressed: () => controller.dismiss(item.id),
                    icon: Icon(Icons.close, semanticLabel: l.actionClose),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
