import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/push/notification_permission.dart';
import '../features/whatsnew/whats_new.dart';

/// One-time prompts once the signed-in app is visible, one after the other: "What's new" after an update, then the
/// notification permission for the update notification.
class StartupPrompts extends ConsumerStatefulWidget {
  const StartupPrompts({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<StartupPrompts> createState() => _StartupPromptsState();
}

class _StartupPromptsState extends ConsumerState<StartupPrompts> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  Future<void> _run() async {
    if (!mounted) return;
    await showWhatsNewIfUpdated(context, ref);
    if (mounted) await askForUpdateNotifications(context, ref);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
