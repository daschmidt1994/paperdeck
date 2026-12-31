import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/accounts/session.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/documents/document_detail_screen.dart';
import '../features/documents/documents_screen.dart';
import '../features/inbox/inbox_screen.dart';
import '../features/labels/labels_screen.dart';
import '../features/notifications/notifications_screen.dart';
import '../features/onboarding/login_screen.dart';
import '../features/pick/pick_bridge.dart';
import '../features/pick/pick_screen.dart';
import '../features/search/search_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/updates/update_screen.dart';
import '../features/updates/update_service.dart';
import '../features/upload/tasks_screen.dart';
import 'shell.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Route paths. Deep link from a push notification: `/documents/<id>?account=<account id>`.
abstract final class Routes {
  static const login = '/login';
  static const addAccount = '/accounts/add';
  static const home = '/home';
  static const documents = '/documents';
  static const labels = '/labels';
  static const inbox = '/inbox';
  static const search = '/search';
  static const settings = '/settings';
  static const tasks = '/tasks';
  static const update = '/update';
  static const notifications = '/notifications';
  static const pick = '/pick';

  static String document(int id) => '/documents/$id';
}

/// Bridges the session state to go_router's refresh mechanism.
class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) {
    ref.listen(sessionProvider, (_, _) => notifyListeners());
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _SessionListenable(ref);
  ref.onDispose(refresh.dispose);
  final picking = ref.watch(pickRequestProvider) != null;
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: picking ? Routes.pick : Routes.home,
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      if (session.isLoading && !session.hasValue) return null;
      final loggedIn = session.value?.isLoggedIn ?? false;
      final loc = state.matchedLocation;
      final onLogin = loc == Routes.login;
      // Pick mode never leaves its screen, except to sign in (the screen explains why and offers it).
      if (picking) {
        if (onLogin) return loggedIn ? Routes.pick : null;
        return loc == Routes.pick ? null : Routes.pick;
      }
      if (!loggedIn) return onLogin ? null : Routes.login;
      if (onLogin) return Routes.home;
      return null;
    },
    routes: [
      GoRoute(path: Routes.login, builder: (context, state) => const LoginScreen()),
      if (picking) GoRoute(path: Routes.pick, builder: (context, state) => const PickScreen()),
      GoRoute(
        path: Routes.addAccount,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const LoginScreen(addAccount: true),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.home, builder: (context, state) => const DashboardScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.documents, builder: (context, state) => const DocumentsScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.labels, builder: (context, state) => const LabelsScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: Routes.inbox, builder: (context, state) => const InboxScreen())],
          ),
        ],
      ),
      GoRoute(
        path: '${Routes.documents}/:id',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => DocumentDetailScreen(
          documentId: int.parse(state.pathParameters['id']!),
          accountId: state.uri.queryParameters['account'],
          // Reuse the list thumbnail during the first frame of the Hero transition.
          thumbnailVersion: state.extra is String ? state.extra as String : null,
        ),
      ),
      GoRoute(
        path: Routes.search,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => SearchScreen(initialQuery: state.uri.queryParameters['q']),
      ),
      GoRoute(
        path: Routes.settings,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: Routes.tasks,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const TasksScreen(),
      ),
      GoRoute(
        path: Routes.update,
        parentNavigatorKey: rootNavigatorKey,
        // The in-app updater only exists on Android.
        redirect: (context, state) => ref.read(updatesSupportedProvider) ? null : Routes.home,
        builder: (context, state) => const UpdateScreen(),
      ),
      GoRoute(
        path: Routes.notifications,
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const NotificationsScreen(),
      ),
    ],
  );
});
