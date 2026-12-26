import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/widgets/common.dart';
import '../features/inbox/inbox_providers.dart';
import '../features/notifications/notifications_providers.dart';
import '../features/notifications/notifications_watcher.dart';
import '../features/sync/sync_service.dart';
import '../features/updates/update_service.dart';
import '../features/upload/add_document_sheet.dart';
import 'startup_prompts.dart';
import 'router.dart';

/// Main scaffold: app title with search / add / settings actions and the four-tab navigation bar.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    // Share the dashboard statistics request for both inbox icon states.
    final count = ref.watch(inboxCountProvider).value ?? 0;
    Widget inboxIcon(IconData icon) => Badge.count(count: count, isLabelVisible: count > 0, child: Icon(icon));

    final unread = ref.watch(unreadCountProvider).value ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          l.appName,
          style: context.text.headlineMedium?.copyWith(color: context.colors.onSurfaceVariant),
        ),
        actions: [
          IconButton(
            tooltip: l.actionSearch,
            icon: const Icon(Icons.search),
            onPressed: () => context.push(Routes.search),
          ),
          IconButton(
            tooltip: unread > 0 ? l.notifBellUnread(unread) : l.notifTitle,
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text(unread >= unreadCountLimit ? '${unreadCountLimit - 1}+' : '$unread'),
              child: const Icon(Icons.notifications_outlined),
            ),
            onPressed: () => context.push(Routes.notifications),
          ),
          IconButton(
            tooltip: l.actionAdd,
            icon: const Icon(Icons.add),
            onPressed: () => showAddDocumentSheet(context),
          ),
          IconButton(
            tooltip: l.uploadTasks,
            icon: const Icon(Icons.task_alt),
            onPressed: () => context.push(Routes.tasks),
          ),
          IconButton(
            tooltip: l.actionSettings,
            icon: Badge(
              smallSize: 8,
              isLabelVisible: ref.watch(availableUpdateProvider) != null,
              child: const Icon(Icons.settings_outlined),
            ),
            onPressed: () => context.push(Routes.settings),
          ),
          const SizedBox(width: 4),
        ],
      ),
      // Tie foreground sync to the lifetime of the authenticated shell.
      body: StartupPrompts(child: NotificationsWatcher(child: SyncScheduler(child: shell))),
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home),
            label: l.navHome,
          ),
          NavigationDestination(
            icon: const Icon(Icons.description_outlined),
            selectedIcon: const Icon(Icons.description),
            label: l.navDocuments,
          ),
          NavigationDestination(
            icon: const Icon(Icons.sell_outlined),
            selectedIcon: const Icon(Icons.sell),
            label: l.navLabels,
          ),
          NavigationDestination(
            icon: inboxIcon(Icons.inbox_outlined),
            selectedIcon: inboxIcon(Icons.inbox),
            label: l.navInbox,
          ),
        ],
      ),
    );
  }
}
