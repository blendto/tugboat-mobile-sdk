import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tugboat/tugboat.dart';

import 'e2e.dart';
import 'nested_nav/screens.dart';

/// Nested navigators with go_router `StatefulShellRoute.indexedStack`, for
/// the walk in `tool/dev/nested-nav-walk` (sample `flutter-stateful`). Run
/// it as its own entry point:
///
/// ```sh
/// flutter run -t lib/nested_nav_stateful_main.dart \
///   --dart-define=TUGBOAT_COLLECTOR_URL=http://localhost:3000
/// ```
///
/// Navigators, each with its own Tugboat observer:
///
/// - root (the router's navigator): the `tabs` shell page and `paywall`,
///   pushed over the shell (`parentNavigatorKey: _rootKey`);
/// - one navigator per branch (`StatefulShellBranch(observers:)`), kept
///   alive side by side in an `IndexedStack`: `home_list`/`home_detail`
///   and `profile_main`/`profile_detail`. The tab bar and "Go to Home tab"
///   switch branches with `goBranch`; there is no tab navigator.
///
/// `lib/nested_nav_main.dart` is the same app on plain `ShellRoute`s.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final collector = await loadE2eCollector();
  runApp(NestedNavApp(router: _router, collector: collector));
}

final _rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');
final _homeKey = GlobalKey<NavigatorState>(debugLabel: 'home');
final _profileKey = GlobalKey<NavigatorState>(debugLabel: 'profile');

void _goBranch(BuildContext context, int index) =>
    StatefulNavigationShell.of(context).goBranch(index);

final GoRouter _router = GoRouter(
  navigatorKey: _rootKey,
  initialLocation: '/home',
  observers: [TugboatReplay.navigatorObserver],
  routes: [
    StatefulShellRoute.indexedStack(
      pageBuilder: (context, state, shell) => nestedNavPage(
        state,
        'tabs',
        NestedNavTabs(
          onSelect: (c, index) => shell.goBranch(index),
          child: shell,
        ),
      ),
      branches: [
        StatefulShellBranch(
          navigatorKey: _homeKey,
          observers: [TugboatReplay.createNavigatorObserver()],
          routes: [nestedNavHomeRoute()],
        ),
        StatefulShellBranch(
          navigatorKey: _profileKey,
          observers: [TugboatReplay.createNavigatorObserver()],
          routes: [nestedNavProfileRoute((c) => _goBranch(c, 0))],
        ),
      ],
    ),
    nestedNavPaywallRoute(_rootKey),
  ],
);
