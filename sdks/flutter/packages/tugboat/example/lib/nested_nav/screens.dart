import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tugboat/tugboat.dart';

import '../e2e.dart';

/// Shared app and screens of the two go_router nested navigator samples
/// (`lib/nested_nav_main.dart`, `lib/nested_nav_stateful_main.dart`) for
/// the walk in `tool/dev/nested-nav-walk`. Each button carries a Tugboat
/// tag and an `e2eId`, both its id, so the walk can check which button
/// each recorded tap hit.

/// A page named [name]: the route name Tugboat records.
Page<void> nestedNavPage(GoRouterState state, String name, Widget child) =>
    MaterialPage<void>(key: state.pageKey, name: name, child: child);

class NestedNavApp extends StatelessWidget {
  const NestedNavApp({
    required this.router,
    required this.collector,
    super.key,
  });

  final GoRouter router;
  final TugboatCollectorConfig? collector;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Tugboat nested navigators',
      routerConfig: router,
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

/// The tab shell: [child] above a bottom bar of two buttons;
/// [onSelect] gets 0 for Home and 1 for Profile.
class NestedNavTabs extends StatelessWidget {
  const NestedNavTabs({required this.child, required this.onSelect, super.key});

  final Widget child;
  final void Function(BuildContext context, int index) onSelect;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: child,
      bottomNavigationBar: SafeArea(
        child: Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: () => onSelect(context, 0),
                child: const Text('Home tab'),
              ).tugboatTag('tab_bar_home').e2eId('tab_bar_home'),
            ),
            Expanded(
              child: TextButton(
                onPressed: () => onSelect(context, 1),
                child: const Text('Profile tab'),
              ).tugboatTag('tab_bar_profile').e2eId('tab_bar_profile'),
            ),
          ],
        ),
      ),
    );
  }
}

class NestedNavAction {
  const NestedNavAction(this.title, this.id, this.run);

  final String title;
  final String id;
  final void Function(BuildContext context) run;
}

/// One screen: its name and a column of buttons.
class NestedNavScreen extends StatelessWidget {
  const NestedNavScreen({
    required this.name,
    required this.actions,
    this.color,
    super.key,
  });

  final String name;
  final List<NestedNavAction> actions;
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
                  ).tugboatTag(action.id).e2eId(action.id),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A "Back from `name`" screen that pops.
NestedNavScreen nestedNavDetail(String name) => NestedNavScreen(
  name: name,
  actions: [NestedNavAction('Back from $name', '${name}_back', (c) => c.pop())],
);

/// The paywall, pushed on the root navigator.
GoRoute nestedNavPaywallRoute(GlobalKey<NavigatorState> rootKey) => GoRoute(
  path: '/paywall',
  parentNavigatorKey: rootKey,
  pageBuilder: (context, state) => nestedNavPage(
    state,
    'paywall',
    NestedNavScreen(
      name: 'paywall',
      color: Colors.orange.shade50,
      actions: [
        NestedNavAction('Close paywall', 'paywall_close', (c) => c.pop()),
      ],
    ),
  ),
);

/// The home tab's routes: `/home` (`home_list`) and `/home/detail`
/// (`home_detail`). "Show in Profile" goes to `/profile/settings`, which
/// shows the profile tab on exactly `[profile_main, profile_detail]`.
GoRoute nestedNavHomeRoute() => GoRoute(
  path: '/home',
  pageBuilder: (context, state) => nestedNavPage(
    state,
    'home_list',
    NestedNavScreen(
      name: 'home_list',
      actions: [
        NestedNavAction(
          'Open item',
          'home_open_item',
          (c) => c.go('/home/detail'),
        ),
        NestedNavAction(
          'Open paywall',
          'home_open_paywall',
          (c) => c.push('/paywall'),
        ),
        NestedNavAction(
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
      pageBuilder: (context, state) =>
          nestedNavPage(state, 'home_detail', nestedNavDetail('home_detail')),
    ),
  ],
);

/// The profile tab's routes: `/profile` (`profile_main`) and
/// `/profile/settings` (`profile_detail`). [goHomeTab] switches to the
/// home tab.
GoRoute nestedNavProfileRoute(void Function(BuildContext) goHomeTab) => GoRoute(
  path: '/profile',
  pageBuilder: (context, state) => nestedNavPage(
    state,
    'profile_main',
    NestedNavScreen(
      name: 'profile_main',
      actions: [
        NestedNavAction(
          'Open settings',
          'profile_open_detail',
          (c) => c.go('/profile/settings'),
        ),
        NestedNavAction('Go to Home tab', 'profile_go_home', goHomeTab),
      ],
    ),
  ),
  routes: [
    GoRoute(
      path: 'settings',
      pageBuilder: (context, state) => nestedNavPage(
        state,
        'profile_detail',
        nestedNavDetail('profile_detail'),
      ),
    ),
  ],
);
