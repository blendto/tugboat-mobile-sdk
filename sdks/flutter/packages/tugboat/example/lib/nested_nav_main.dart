import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tugboat/tugboat.dart';

import 'e2e.dart';

/// Nested navigators with go_router, for the cross-navigator claim walk
/// (`tool/dev/nested-nav-walk`, BLE-926). Run it as its own entry point:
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
///   and `profile_main`/`profile_detail`.
///
/// Route names are the page names. Buttons carry `e2eId`s for the Maestro
/// walk.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final collector = await loadE2eCollector();
  runApp(NestedNavApp(collector: collector));
}

final _rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');
final _tabsKey = GlobalKey<NavigatorState>(debugLabel: 'tabs');
final _homeKey = GlobalKey<NavigatorState>(debugLabel: 'home');
final _profileKey = GlobalKey<NavigatorState>(debugLabel: 'profile');

final _tabsObserver = TugboatReplay.createNavigatorObserver();
final _homeObserver = TugboatReplay.createNavigatorObserver();
final _profileObserver = TugboatReplay.createNavigatorObserver();

Page<void> _page(GoRouterState state, String name, Widget child) =>
    MaterialPage<void>(key: state.pageKey, name: name, child: child);

final GoRouter nestedNavRouter = GoRouter(
  navigatorKey: _rootKey,
  initialLocation: '/home',
  observers: [TugboatReplay.navigatorObserver],
  routes: [
    ShellRoute(
      navigatorKey: _tabsKey,
      observers: [_tabsObserver],
      pageBuilder: (context, state, child) =>
          _page(state, 'tabs', _TabsScaffold(child: child)),
      routes: [
        ShellRoute(
          navigatorKey: _homeKey,
          observers: [_homeObserver],
          pageBuilder: (context, state, child) =>
              _page(state, 'tab_home', child),
          routes: [
            GoRoute(
              path: '/home',
              pageBuilder: (context, state) => _page(
                state,
                'home_list',
                _Screen(
                  name: 'home_list',
                  actions: [
                    _Action(
                      'Open item',
                      'home_open_item',
                      (c) => c.go('/home/detail'),
                    ),
                    _Action(
                      'Open paywall',
                      'home_open_paywall',
                      (c) => c.push('/paywall'),
                    ),
                    _Action(
                      'Show in Profile',
                      'home_show_in_profile',
                      (c) => c.go('/profile/settings'),
                    ),
                  ],
                ),
              ),
              routes: [
                GoRoute(
                  path: 'detail',
                  pageBuilder: (context, state) => _page(
                    state,
                    'home_detail',
                    _Screen(
                      name: 'home_detail',
                      actions: [
                        _Action(
                          'Back from home_detail',
                          'home_detail_back',
                          (c) => c.pop(),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        ShellRoute(
          navigatorKey: _profileKey,
          observers: [_profileObserver],
          pageBuilder: (context, state, child) =>
              _page(state, 'tab_profile', child),
          routes: [
            GoRoute(
              path: '/profile',
              pageBuilder: (context, state) => _page(
                state,
                'profile_main',
                _Screen(
                  name: 'profile_main',
                  actions: [
                    _Action(
                      'Open settings',
                      'profile_open_detail',
                      (c) => c.go('/profile/settings'),
                    ),
                    _Action(
                      'Go to Home tab',
                      'profile_go_home',
                      (c) => c.go('/home'),
                    ),
                  ],
                ),
              ),
              routes: [
                GoRoute(
                  path: 'settings',
                  pageBuilder: (context, state) => _page(
                    state,
                    'profile_detail',
                    _Screen(
                      name: 'profile_detail',
                      actions: [
                        _Action(
                          'Back from profile_detail',
                          'profile_detail_back',
                          (c) => c.pop(),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/paywall',
      parentNavigatorKey: _rootKey,
      pageBuilder: (context, state) => _page(
        state,
        'paywall',
        _Screen(
          name: 'paywall',
          color: Colors.orange.shade50,
          actions: [_Action('Close paywall', 'paywall_close', (c) => c.pop())],
        ),
      ),
    ),
  ],
);

class NestedNavApp extends StatelessWidget {
  const NestedNavApp({this.collector, super.key});

  final TugboatCollectorConfig? collector;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Tugboat nested navigators',
      routerConfig: nestedNavRouter,
      builder: (context, child) => TugboatReplay.wrapApp(
        config: TugboatReplayConfig(
          appInfo: const TugboatCollectorAppInfo(
            name: 'Tugboat nested navigators',
            version: '1.0.0',
            buildNumber: '1',
            installationId: 'nested-nav-installation',
            appId: 'com.example.tugboat.demo',
          ),
          collector: collector,
          enabled: collector != null,
        ),
        child: child!,
      ),
    );
  }
}

/// The tab shell: the tab navigator above a bottom bar of two buttons.
class _TabsScaffold extends StatelessWidget {
  const _TabsScaffold({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: child,
      bottomNavigationBar: SafeArea(
        child: Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: () => context.go('/home'),
                child: const Text('Home tab'),
              ).e2eId('tab_bar_home'),
            ),
            Expanded(
              child: TextButton(
                onPressed: () => context.go('/profile'),
                child: const Text('Profile tab'),
              ).e2eId('tab_bar_profile'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Action {
  const _Action(this.title, this.id, this.run);

  final String title;
  final String id;
  final void Function(BuildContext context) run;
}

class _Screen extends StatelessWidget {
  const _Screen({required this.name, required this.actions, this.color});

  final String name;
  final List<_Action> actions;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color ?? Theme.of(context).colorScheme.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(name, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              for (final action in actions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: FilledButton(
                    onPressed: () => action.run(context),
                    child: Text(action.title),
                  ).e2eId(action.id),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
