import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../core/accounts/session.dart';
import '../security/app_lock.dart';
import '../upload/add_document_sheet.dart';
import 'widget_actions.dart';
import 'widget_bridge.dart';

/// Where a widget tap leads: a router location, or the add-document flow with a fixed source.
class WidgetTarget {
  const WidgetTarget({this.location, this.addSource});
  final String? location;
  final AddSource? addSource;

  @override
  bool operator ==(Object other) => other is WidgetTarget && other.location == location && other.addSource == addSource;

  @override
  int get hashCode => Object.hash(location, addSource);
}

/// Maps an action to its target; "open the app" needs none.
WidgetTarget? widgetTarget(WidgetAction action) => switch (action) {
  WidgetOpenApp() => null,
  WidgetScan() => const WidgetTarget(addSource: AddSource.scanner),
  WidgetUpload() => const WidgetTarget(addSource: AddSource.picker),
  WidgetOpenInbox() => const WidgetTarget(location: Routes.inbox),
  WidgetSearch() => const WidgetTarget(location: Routes.search),
  WidgetOpenDocument(:final id, :final accountId) => WidgetTarget(
    location: accountId == null
        ? Routes.document(id)
        : '${Routes.document(id)}?account=${Uri.encodeQueryComponent(accountId)}',
  ),
};

/// Handles widget taps on cold and warm start: waits for the stored session and the app lock, then navigates.
/// When nobody is logged in the router's redirect shows the login screen and the action is dropped.
final widgetLaunchProvider = Provider<void>((ref) {
  final bridge = ref.watch(widgetBridgeProvider);
  if (!bridge.supported) return;
  final subscription = bridge.launches.listen((action) => unawaited(_handle(ref, action)), onError: (Object _) {});
  ref.onDispose(subscription.cancel);
});

Future<void> _handle(Ref ref, WidgetAction action) async {
  final target = widgetTarget(action);
  if (target == null) return;
  final session = await ref.read(sessionProvider.future);
  if (!ref.mounted || !session.isLoggedIn) return;
  await untilUnlocked(ref);
  if (!ref.mounted) return;
  final location = target.location;
  if (location != null) {
    ref.read(routerProvider).go(location);
    return;
  }
  final context = await rootContext(ref);
  if (context != null && context.mounted) await addDocumentFrom(context, target.addSource!);
}

/// The root navigator exists once the router has been built; gives a cold start a few frames.
Future<BuildContext?> rootContext(Ref ref) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    final context = rootNavigatorKey.currentContext;
    if (context != null && context.mounted) return context;
    await WidgetsBinding.instance.endOfFrame;
    if (!ref.mounted) return null;
  }
  return null;
}

/// The scanner, file picker or upload form must not start in front of the lock screen: wait until the content is
/// uncovered. Also used for files shared from other apps (`share_intake.dart`).
Future<void> untilUnlocked(Ref ref) => untilUncovered(ref.read(appLockCoverProvider), () => ref.mounted);

/// [untilUnlocked] for widgets, which have no [Ref] (`pick_screen.dart`).
Future<void> untilUncovered(ValueNotifier<bool> covered, bool Function() mounted) async {
  // Re-check after a frame: a resume can lock the app right after the tap arrived.
  for (var round = 0; round < 2; round++) {
    while (covered.value) {
      final changed = Completer<void>();
      void listener() {
        if (!changed.isCompleted) changed.complete();
      }

      covered.addListener(listener);
      await changed.future;
      covered.removeListener(listener);
      if (!mounted()) return;
    }
    await WidgetsBinding.instance.endOfFrame;
  }
}
