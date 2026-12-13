// Taps claim route changes across nested navigators (BLE-929, BLE-930): a
// tap claims a change on the navigator it landed in (the deepest visible
// one) or on an ancestor of it, never on a descendant or a sibling. These are
// the Dart twins of conformance/engine/scenario/navigation-claim-*.json,
// which only the C++ runner runs. The navigators here are real: a nested
// navigator's host is the route whose subtree holds it, and an offstage
// branch (ticker mode off) is never where a tap lands.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/tugboat.dart';

const _window = Duration(milliseconds: 1250);

/// One observed navigator change, replayed into the controller by [_Walk].
class _Fact {
  _Fact(this.type, this.route, this.navigator, this.departing);

  final String type;
  final Route<dynamic>? route;
  final NavigatorState navigator;
  final Route<dynamic>? departing;
}

/// Queues what one navigator reports, as `TugboatNavigatorObserver` would.
class _Recorder extends NavigatorObserver {
  _Recorder(this.log);

  final List<_Fact> log;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      log.add(_Fact('route_push', route, navigator!, previousRoute));

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      log.add(_Fact('route_pop', previousRoute, navigator!, route));

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      log.add(_Fact('route_replace', newRoute, navigator!, oldRoute));
}

Route<void> _page(String name, Widget child) => PageRouteBuilder<void>(
  settings: RouteSettings(name: name),
  transitionDuration: Duration.zero,
  reverseTransitionDuration: Duration.zero,
  pageBuilder: (_, _, _) => child,
);

/// A nested navigator showing [initial], observed into [log].
Widget _stack(GlobalKey<NavigatorState> key, String initial, List<_Fact> log) =>
    Navigator(
      key: key,
      observers: [_Recorder(log)],
      initialRoute: initial,
      onGenerateRoute: (settings) =>
          _page(settings.name!, Text(settings.name!)),
    );

/// The walk's tree with a tab navigator (go_router `ShellRoute`, React
/// Navigation tabs): root -> `tabs` page -> tab navigator -> one stack per
/// tab route.
class _TabTree {
  final log = <_Fact>[];
  final root = GlobalKey<NavigatorState>();
  final tabs = GlobalKey<NavigatorState>();
  final home = GlobalKey<NavigatorState>();
  final profile = GlobalKey<NavigatorState>();

  Route<void> tab(String name) => _page(
    name,
    name == 'tab_home'
        ? _stack(home, 'home_list', log)
        : _stack(profile, 'profile_main', log),
  );

  Widget app() => MaterialApp(
    navigatorKey: root,
    navigatorObservers: [_Recorder(log)],
    initialRoute: 'tabs',
    onGenerateRoute: (settings) => settings.name == 'tabs'
        ? _page(
            'tabs',
            Navigator(
              key: tabs,
              observers: [_Recorder(log)],
              initialRoute: 'tab_home',
              onGenerateRoute: (s) => tab(s.name!),
            ),
          )
        : _page(settings.name!, Text(settings.name!)),
  );
}

/// Branch navigators that share one host (go_router
/// `StatefulShellRoute.indexedStack`): the shell keeps both, and only the
/// active one has ticker mode on.
class _ShellTree {
  final log = <_Fact>[];
  final root = GlobalKey<NavigatorState>();
  final home = GlobalKey<NavigatorState>();
  final profile = GlobalKey<NavigatorState>();
  final active = ValueNotifier<int>(0);

  Widget app() => MaterialApp(
    navigatorKey: root,
    navigatorObservers: [_Recorder(log)],
    initialRoute: 'shell',
    onGenerateRoute: (settings) => _page(
      settings.name!,
      settings.name != 'shell'
          ? Text(settings.name!)
          : ValueListenableBuilder<int>(
              valueListenable: active,
              builder: (_, index, _) => Stack(
                children: [
                  for (final (i, key, initial) in [
                    (0, home, 'home_list'),
                    (1, profile, 'profile_main'),
                  ])
                    Offstage(
                      offstage: index != i,
                      child: TickerMode(
                        enabled: index == i,
                        child: _stack(key, initial, log),
                      ),
                    ),
                ],
              ),
            ),
    ),
  );
}

/// Drives a controller over a real tree: facts reach it only when replayed,
/// so a tap can go down before the navigation it causes is reported.
class _Walk {
  _Walk(this.tester, this.log);

  final WidgetTester tester;
  final List<_Fact> log;
  late final TugboatReplayController controller;
  final _boundary = GlobalKey();
  var _pointer = 0;

  /// Starts recording over [app]. With [only], just the first screens it
  /// keeps are reported, as when the others came before recording.
  Future<void> start(Widget app, {bool Function(_Fact)? only}) async {
    await tester.pumpWidget(RepaintBoundary(key: _boundary, child: app));
    controller = TugboatReplayController(
      config: const TugboatReplayConfig(
        enabled: true,
        settleDelay: Duration.zero,
        interactionClaimWindow: _window,
        enableGlobalPointerCapture: false,
        capturePixelRatio: 1.0,
      ),
      boundaryKey: _boundary,
    );
    controller.debugExecuteCapture =
        ({required trigger, required force}) async =>
            controller.debugSeedFrame(trigger: trigger);
    controller.start(const Size(390, 844), 'test');
    addTearDown(controller.dispose);
    // The first screens, parent first, as the observers saw them.
    if (only != null) log.retainWhere(only);
    await report();
  }

  /// Replays the queued facts into the controller, in order.
  Future<void> report() async {
    final facts = List<_Fact>.of(log);
    log.clear();
    await tester.runAsync(() async {
      for (final fact in facts) {
        await controller.route(
          fact.type,
          fact.route,
          navigatorState: fact.navigator,
          departingRoute: fact.departing,
        );
      }
    });
  }

  /// A tap whose press causes [navigate]: down, the navigation, its facts,
  /// up. The tree is then rebuilt, and what it showed is reported.
  Future<void> tap([void Function()? navigate]) async {
    final pointer = ++_pointer;
    controller.recordPointerDown(const Offset(100, 200), pointer: pointer);
    navigate?.call();
    await report();
    // In real time, so the claim-window sweep is no fake-async timer.
    await tester.runAsync(() async {
      controller.recordPointerUp(const Offset(100, 200), pointer: pointer);
    });
    await tester.pump();
    await tester.pump();
    // What the rebuild showed (a new tab's first screen), as an observer
    // reports it during the frame.
    await report();
  }

  List<Map<String, Object?>> get changes => [
    for (final event in controller.session!.events)
      if (event.type == 'route_change' &&
          event.data['navigation'] != 'session_start')
        event.data,
  ];

  Map<String, Object?> change(String route) =>
      changes.lastWhere((data) => data['route'] == route);
}

void _expectClaimed(Map<String, Object?> data) {
  expect(data['causeOutcome'], 'claimed');
  expect(data['navigationOrigin'], 'interaction');
  expect(data['causeEventId'], isNotNull);
}

void _expectRefused(Map<String, Object?> data, String outcome) {
  expect(data['causeOutcome'], outcome);
  expect(data['navigationOrigin'], 'automatic_or_unknown');
  expect(data.containsKey('causeEventId'), isFalse);
}

void main() {
  // navigation-claim-child-to-parent.json
  testWidgets('a tap in a tab\'s stack claims a push on the root stack, two '
      'levels up', (tester) async {
    final tree = _TabTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(() => tree.root.currentState!.pushNamed('paywall'));
    _expectClaimed(walk.change('paywall'));
  });

  // navigation-claim-tab-after-parent-screen.json
  testWidgets('a tab tap right after a root-level screen closed claims the '
      'tab switch', (tester) async {
    final tree = _TabTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(() => tree.root.currentState!.pushNamed('paywall'));
    await walk.tap(() => tree.root.currentState!.pop());
    _expectClaimed(walk.change('tabs'));
    // The visible route is the root's `tabs` now; the tap still lands in
    // home, under the tab navigator that switches tabs.
    await walk.tap(
      () => tree.tabs.currentState!.pushReplacement(tree.tab('tab_profile')),
    );
    _expectClaimed(walk.change('tab_profile'));
  });

  // The Flutter ShellRoute walk (tool/dev/nested-nav-walk), step 5: only
  // the visible stack's first screen was reported, so the root and tab
  // stacks are unseen until the paywall push.
  testWidgets('a tab tap after a root-level screen closed claims the tab '
      'switch when the root and tab stacks were never reported', (
    tester,
  ) async {
    final tree = _TabTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(
      tree.app(),
      only: (fact) => identical(fact.navigator, tree.home.currentState),
    );
    await walk.tap(() => tree.root.currentState!.pushNamed('paywall'));
    _expectClaimed(walk.change('paywall'));
    await walk.tap(() => tree.root.currentState!.pop());
    _expectClaimed(walk.change('tabs'));
    await walk.tap(() => tree.tabs.currentState!.push(tree.tab('tab_profile')));
    _expectClaimed(walk.change('tab_profile'));
  });

  // navigation-claim-tab-switch-from-tab.json
  testWidgets('a tab switch from a button inside a tab claims the tap, and '
      'the next tap lands in the new tab', (tester) async {
    final tree = _TabTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(
      () => tree.tabs.currentState!.pushReplacement(tree.tab('tab_profile')),
    );
    await walk.tap(
      () => tree.tabs.currentState!.pushReplacement(tree.tab('tab_home')),
    );
    _expectClaimed(walk.change('tab_home'));
    await walk.tap(() => tree.home.currentState!.pushNamed('home_detail'));
    _expectClaimed(walk.change('home_detail'));
  });

  // navigation-claim-first-fact-in-report.json
  testWidgets('one tap, several facts: only the first claims', (tester) async {
    final tree = _TabTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(() {
      tree.root.currentState!.pushNamed('paywall');
      tree.home.currentState!.pushNamed('home_detail');
    });
    _expectClaimed(walk.change('paywall'));
    _expectRefused(walk.change('home_detail'), 'none');
  });

  // navigation-claim-tab-reset.json
  testWidgets('a tap that pops its own stack to the first screen claims the '
      'pop', (tester) async {
    final tree = _TabTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(() => tree.home.currentState!.pushNamed('home_detail'));
    await walk.tap(
      () => tree.home.currentState!.popUntil((route) => route.isFirst),
    );
    _expectClaimed(walk.change('home_list'));
  });

  // navigation-claim-navigator-mismatch.json
  testWidgets('a tap in one branch never claims a change in a sibling '
      'branch, and stays claimable', (tester) async {
    final tree = _ShellTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    walk.controller.recordPointerDown(const Offset(100, 200), pointer: 9);
    tree.profile.currentState!.pushNamed('profile_detail');
    await walk.report();
    await tester.runAsync(() async {
      walk.controller.recordPointerUp(const Offset(100, 200), pointer: 9);
    });
    _expectRefused(walk.change('profile_detail'), 'navigator_mismatch');
    tree.home.currentState!.pushNamed('home_detail');
    await walk.report();
    _expectClaimed(walk.change('home_detail'));
  });

  // navigation-claim-descendant-refused.json
  testWidgets('a tap on a root-level screen never claims a change in a '
      'navigator nested below it', (tester) async {
    final tree = _TabTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(() => tree.root.currentState!.pushNamed('paywall'));
    // On the paywall the tap lands in the root stack; home, under the
    // covered tabs route, is its descendant.
    await walk.tap(() => tree.home.currentState!.pushNamed('home_detail'));
    _expectRefused(walk.change('home_detail'), 'navigator_mismatch');
  });

  // navigation-claim-shared-host-stale-branch.json
  testWidgets('StatefulShellRoute: after a branch switch that records no '
      'route change, a tap in the shown branch refuses a change in the '
      'other branch', (tester) async {
    final tree = _ShellTree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    // goBranch(1): no navigator callback. A tap in profile claims profile's push.
    tree.active.value = 1;
    await tester.pump();
    await walk.tap(
      () => tree.profile.currentState!.pushNamed('profile_detail'),
    );
    _expectClaimed(walk.change('profile_detail'));
    // goBranch(0): still no callback, so the visible route stays profile's.
    // The tap lands in home, the only branch with ticker mode on.
    tree.active.value = 0;
    await tester.pump();
    await walk.tap(() => tree.profile.currentState!.pop());
    _expectRefused(walk.change('profile_main'), 'navigator_mismatch');
  });
}
