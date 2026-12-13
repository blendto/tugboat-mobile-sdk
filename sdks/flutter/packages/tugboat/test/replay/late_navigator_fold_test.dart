// A nested navigator that appears after launch folds its first screen into
// the route change that showed it (BLE-934): while the change on its parent
// whose route hosts it still waits for its route capture, the navigator's
// first push records nothing and renames that change to the screen. These
// are the Dart twins of
// conformance/engine/scenario/navigation-late-navigator-*.json, which only
// the C++ runner runs. The navigators are real: a nested navigator's host is
// the route whose subtree holds it.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/tugboat.dart';

/// Long enough that a route change still waits when the facts of the
/// rebuild it caused arrive.
const _settle = Duration(milliseconds: 150);

/// One observed navigator change, replayed into the controller by [_Walk].
class _Fact {
  _Fact(this.type, this.route, this.navigator, this.departing);

  final String type;
  final Route<dynamic>? route;
  final NavigatorState navigator;
  final Route<dynamic>? departing;
}

/// Queues what one navigator reports, as `TugboatNavigatorObserver` would
/// (a push names no departing route).
class _Recorder extends NavigatorObserver {
  _Recorder(this.log);

  final List<_Fact> log;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      log.add(_Fact('route_push', route, navigator!, null));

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

/// root (`home`, or `tabs`) -> `tabs` page -> tab navigator -> one stack per
/// tab route. Root's `home` hosts a `panel` navigator once [showPanel] is
/// set.
class _Tree {
  _Tree({this.initial = 'home'});

  final String initial;
  final log = <_Fact>[];
  final root = GlobalKey<NavigatorState>();
  final tabs = GlobalKey<NavigatorState>();
  final home = GlobalKey<NavigatorState>();
  final profile = GlobalKey<NavigatorState>();
  final panel = GlobalKey<NavigatorState>();
  final showPanel = ValueNotifier<bool>(false);

  Route<void> tab(String name) => _page(
    name,
    name == 'tab_home'
        ? _stack(home, 'home_list', log)
        : _stack(profile, 'profile_main', log),
  );

  Widget _tabs() => Navigator(
    key: tabs,
    observers: [_Recorder(log)],
    initialRoute: 'tab_home',
    onGenerateRoute: (s) => tab(s.name!),
  );

  Widget _home() => ValueListenableBuilder<bool>(
    valueListenable: showPanel,
    builder: (_, show, _) =>
        show ? _stack(panel, 'panel_main', log) : const Text('home'),
  );

  Widget app() => MaterialApp(
    navigatorKey: root,
    navigatorObservers: [_Recorder(log)],
    initialRoute: initial,
    onGenerateRoute: (settings) => switch (settings.name) {
      'tabs' => _page('tabs', _tabs()),
      'home' => _page('home', _home()),
      final name => _page(name!, Text(name)),
    },
  );
}

/// Drives a controller over a real tree in real time: facts reach it only
/// when replayed, and a route change waits [_settle] for its capture.
class _Walk {
  _Walk(this.tester, this.log);

  final WidgetTester tester;
  final List<_Fact> log;
  late final TugboatReplayController controller;
  final _boundary = GlobalKey();
  var _pointer = 0;
  var _mark = 0;

  Future<void> start(Widget app) async {
    await tester.pumpWidget(RepaintBoundary(key: _boundary, child: app));
    controller = TugboatReplayController(
      config: const TugboatReplayConfig(
        enabled: true,
        settleDelay: _settle,
        interactionClaimWindow: Duration(milliseconds: 1250),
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
    await report();
    await settle();
  }

  /// Replays the queued facts into the controller, in order, without
  /// waiting for their route captures.
  Future<void> report() async {
    final facts = List<_Fact>.of(log);
    log.clear();
    await tester.runAsync(() async {
      for (final fact in facts) {
        controller.route(
          fact.type,
          fact.route,
          navigatorState: fact.navigator,
          departingRoute: fact.departing,
        );
      }
    });
  }

  /// Every waiting route change is recorded: its deadline passes in real
  /// time, and its capture needs frames.
  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      if (i >= 8 && !controller.debugRouteCapturePending) return;
    }
  }

  /// A tap whose press causes [navigate]: down, the navigation and its
  /// facts, up, then the rebuild and its facts. With [settleFirst], the
  /// change is recorded before the rebuild is reported.
  Future<void> tap(
    void Function() navigate, {
    bool settleFirst = false,
    void Function()? afterRebuild,
  }) async {
    _mark = controller.session!.events.length;
    final pointer = ++_pointer;
    controller.recordPointerDown(const Offset(100, 200), pointer: pointer);
    navigate();
    await report();
    await tester.runAsync(() async {
      controller.recordPointerUp(const Offset(100, 200), pointer: pointer);
    });
    if (settleFirst) await settle();
    await tester.pump();
    await tester.pump();
    if (afterRebuild != null) {
      afterRebuild();
      await tester.pump();
      await tester.pump();
    }
    await report();
    await settle();
  }

  /// The route changes since the last tap went down (before any tap, since
  /// the start).
  List<Map<String, Object?>> get changes => [
    for (final event in controller.session!.events.skip(_mark))
      if (event.type == 'route_change' &&
          event.data['navigation'] != 'session_start')
        event.data,
  ];

  Map<String, Object?> change(String route) =>
      changes.singleWhere((data) => data['route'] == route);
}

void _expectClaimed(Map<String, Object?> data) {
  expect(data['causeOutcome'], 'claimed');
  expect(data['navigationOrigin'], 'interaction');
  expect(data['causeEventId'], isNotNull);
}

List<Object?> _stackRoutes(Map<String, Object?> data) => [
  for (final entry in data['routeStack']! as List<Object?>)
    (entry! as Map<String, Object?>)['route'],
];

void main() {
  // navigation-late-navigator-fold-waiting-change.json
  testWidgets('a pushed screen\'s nested navigators fold their first screens '
      'into its waiting route change', (tester) async {
    final tree = _Tree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(() => tree.root.currentState!.pushNamed('tabs'));
    expect(walk.changes, hasLength(1));
    final change = walk.change('home_list');
    expect(change['navigation'], 'route_push');
    expect(change['fromRoute'], 'home');
    _expectClaimed(change);
    expect(_stackRoutes(change), ['home_list']);
    expect(change['parentNavigatorId'], isNotNull);
    expect(change['navigatorId'], isNot(change['parentNavigatorId']));
  });

  // navigation-late-navigator-after-commit.json
  testWidgets('a nested navigator whose first screen arrives after its '
      'host\'s change was recorded pushes it as before', (tester) async {
    final tree = _Tree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(
      () => tree.root.currentState!.pushNamed('tabs'),
      settleFirst: true,
    );
    _expectClaimed(walk.change('tabs'));
    // The tab navigator's first push is a change of its own, with no cause;
    // the home stack inside tab_home then folds into it while it waits.
    expect(walk.changes, hasLength(2));
    final late = walk.change('home_list');
    expect(late['navigation'], 'route_push');
    expect(late['fromRoute'], 'tabs');
    expect(late['causeOutcome'], 'none');
  });

  // navigation-late-navigator-other-host.json
  testWidgets('a nested navigator hosted by another route does not fold into '
      'the waiting change', (tester) async {
    final tree = _Tree();
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(() {
      tree.root.currentState!.pushNamed('detail');
      // A navigator appears inside home, the covered route.
      tree.showPanel.value = true;
    });
    _expectClaimed(walk.change('detail'));
    final panel = walk.change('panel_main');
    expect(panel['navigation'], 'route_push');
    expect(panel['causeOutcome'], 'none');
  });

  // navigation-late-navigator-tab-switch.json
  testWidgets('a tab switch that mounts the new tab\'s stack records one '
      'route change, named by its first screen', (tester) async {
    final tree = _Tree(initial: 'tabs');
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    // The first screens, replayed as live pushes, fold the same way: root's
    // push of tabs is recorded as home_list.
    expect(walk.changes.map((data) => data['route']), ['home_list']);
    await walk.tap(
      () => tree.tabs.currentState!.pushReplacement(tree.tab('tab_profile')),
    );
    expect(walk.changes, hasLength(1));
    final change = walk.change('profile_main');
    expect(change['navigation'], 'route_replace');
    expect(change['fromRoute'], 'home_list');
    _expectClaimed(change);
    // The next push on the profile stack is a change of its own.
    await walk.tap(
      () => tree.profile.currentState!.pushNamed('profile_detail'),
    );
    final detail = walk.change('profile_detail');
    expect(detail['fromRoute'], 'profile_main');
    expect(detail['navigatorId'], change['navigatorId']);
    _expectClaimed(detail);
  });

  // navigation-late-navigator-fold-deep-link.json
  testWidgets('a new stack that opens with a screen on top records one route '
      'change, named by that screen', (tester) async {
    final tree = _Tree(initial: 'tabs');
    final walk = _Walk(tester, tree.log);
    await walk.start(tree.app());
    await walk.tap(
      () => tree.tabs.currentState!.pushReplacement(tree.tab('tab_profile')),
      // go_router's /profile/detail: the stack mounts, then pushes detail.
      afterRebuild: () =>
          tree.profile.currentState!.pushNamed('profile_detail'),
    );
    expect(walk.changes, hasLength(1));
    final change = walk.change('profile_detail');
    expect(change['navigation'], 'route_replace');
    expect(change['fromRoute'], 'home_list');
    expect(_stackRoutes(change), ['profile_main', 'profile_detail']);
    _expectClaimed(change);
    // Once it is recorded, a pop on the profile stack is a change of its own.
    await walk.tap(() => tree.profile.currentState!.pop());
    final pop = walk.change('profile_main');
    expect(pop['navigation'], 'route_pop');
    _expectClaimed(pop);
  });
}
