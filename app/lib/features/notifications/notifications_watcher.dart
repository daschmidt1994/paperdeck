import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'notifications_providers.dart';

/// Keeps the unread badge fresh: on app resume and every [interval] while the app is in the foreground.
/// (A push arriving while the app runs bumps [pushArrivalsProvider] and refreshes the badge directly.)
class NotificationsWatcher extends ConsumerStatefulWidget {
  const NotificationsWatcher({super.key, required this.child, this.interval = const Duration(minutes: 2)});
  final Widget child;
  final Duration interval;

  @override
  ConsumerState<NotificationsWatcher> createState() => _NotificationsWatcherState();
}

class _NotificationsWatcherState extends ConsumerState<NotificationsWatcher> {
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resume, onInactive: _stop);
    _schedule();
  }

  void _stop() => _timer?.cancel();

  void _refresh() {
    ref.invalidate(pushConnectionProvider);
    ref.invalidate(unreadCountProvider);
  }

  void _resume() {
    _refresh();
    _schedule();
  }

  void _schedule() {
    _stop();
    _timer = Timer.periodic(widget.interval, (_) => _refresh());
  }

  @override
  void dispose() {
    _stop();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
