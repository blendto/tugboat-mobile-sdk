import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tugboat/tugboat.dart';

import 'e2e.dart';
import 'nested_nav/screens.dart';

/// Nested navigators with plain go_router `ShellRoute`s, for the walk in
/// `tool/dev/nested-nav-walk` (sample `flutter`). Run it as its own entry
/// point:
///
/// ```sh
/// flutter run -t lib/nested_nav_main.dart \
///   --dart-define=TUGBOAT_COLLECTOR_URL=http://localhost:3000
/// ```
///
/// Navigators, each with its own Tugboat observer:
///
/// - root (the router's navigator): the `tabs` shell page and `paywall`,
///   pushed over the shell (`parentNavigatorKey: _rootKey`);
/// - the tab shell (`ShellRoute(observers:)`): `tab_home` or `tab_profile`
///   (each a nested `ShellRoute`), with a bottom bar outside it;
/// - one stack per tab (`ShellRoute(observers:)`): `home_list`/`home_detail`
///   and `profile_main`/`profile_detail`. Switching tabs replaces the tab's
///   shell, so each visit builds a new tab navigator.
///
/// `lib/nested_nav_stateful_main.dart` is the same app on
/// `StatefulShellRoute.indexedStack`.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final collector = await loadE2eCollector();
  runApp(NestedNavApp(router: _router, collector: collector));
}

final _rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');
final _tabsKey = GlobalKey<NavigatorState>(debugLabel: 'tabs');
final _homeKey = GlobalKey<NavigatorState>(debugLabel: 'home');
final _profileKey = GlobalKey<NavigatorState>(debugLabel: 'profile');

final GoRouter _router = GoRouter(
  navigatorKey: _rootKey,
  initialLocation: '/home',
  observers: [TugboatReplay.navigatorObserver],
  routes: [
    ShellRoute(
      navigatorKey: _tabsKey,
      observers: [TugboatReplay.createNavigatorObserver()],
      pageBuilder: (context, state, child) => nestedNavPage(
        state,
        'tabs',
        NestedNavTabs(
          onSelect: (c, index) => c.go(index == 0 ? '/home' : '/profile'),
          child: child,
        ),
      ),
      routes: [
        ShellRoute(
          navigatorKey: _homeKey,
          observers: [TugboatReplay.createNavigatorObserver()],
          pageBuilder: (context, state, child) =>
              nestedNavPage(state, 'tab_home', child),
          routes: [nestedNavHomeRoute()],
        ),
        ShellRoute(
          navigatorKey: _profileKey,
          observers: [TugboatReplay.createNavigatorObserver()],
          pageBuilder: (context, state, child) =>
              nestedNavPage(state, 'tab_profile', child),
          routes: [nestedNavProfileRoute((c) => c.go('/home'))],
        ),
      ],
    ),
    nestedNavPaywallRoute(_rootKey),
  ],
);
