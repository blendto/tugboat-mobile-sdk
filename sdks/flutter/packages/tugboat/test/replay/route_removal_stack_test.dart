// An invisible route removal (BLE-739) drops the routes it names from the
// navigator's stack, with no route_change, route epoch or capture. These are
// the Dart twins of conformance/engine/scenario/navigation-remove-*.json (the
// scenario runner does not model navigation steps).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/tugboat.dart';

const _config = TugboatReplayConfig(
  enabled: true,
  emitSceneInventory: true,
  emitViewportSemanticMap: true,
  emitCaptureDiagnostics: true,
  acceptActionContext: true,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  enableGlobalPointerCapture: false,
  capturePixelRatio: 1.0,
);

PageRoute<void> _route(String name) => PageRouteBuilder<void>(
  settings: RouteSettings(name: name),
  transitionDuration: Duration.zero,
  pageBuilder: (_, _, _) => const SizedBox.shrink(),
);

List<String?> _stack(Map<String, Object?> data) => [
  for (final entry in data['routeStack']! as List<Object?>)
    (entry! as Map<String, Object?>)['route'] as String?,
];

class _Rig {
  _Rig(this.controller, this.navigator);

  final TugboatReplayController controller;
  final NavigatorState navigator;

  Future<void> push(Route<dynamic> route) =>
      controller.route('route_push', route, navigatorState: navigator);

  Future<void> remove(Route<dynamic> departing, Route<dynamic>? destination) =>
      controller.route(
        'route_remove',
        destination,
        navigatorState: navigator,
        departingRoute: departing,
      );

  List<TugboatEvent> get changes => controller.session!.events
      .where((event) => event.type == 'route_change')
      .toList();
}

Future<_Rig> _rig(WidgetTester tester) async {
  final rootKey = GlobalKey();
  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigatorKey,
      home: RepaintBoundary(
        key: rootKey,
        child: const SizedBox(width: 390, height: 844),
      ),
    ),
  );
  final controller = TugboatReplayController(
    config: _config,
    boundaryKey: rootKey,
  );
  controller.debugExecuteCapture = ({required trigger, required force}) async =>
      controller.debugSeedFrame(trigger: trigger);
  controller.start(const Size(390, 844), 'test');
  addTearDown(controller.dispose);
  return _Rig(controller, navigatorKey.currentState!);
}

void main() {
  // Each test is the exact twin of the conformance fixture it names: same
  // stack, same facts (departing route, route named), same expected
  // routeStack and stackRevision.

  // navigation-remove-middle-then-push.json
  testWidgets('remove B naming the visible route C, then push D', (
    tester,
  ) async {
    final rig = await _rig(tester);
    final a = _route('/a');
    final b = _route('/b');
    final c = _route('/c');
    await tester.runAsync(() async {
      await rig.push(a);
      await rig.push(b);
      await rig.push(c);
      final before = rig.changes.length;
      await rig.remove(b, c);
      expect(rig.changes, hasLength(before));
      await rig.push(_route('/d'));
    });
    expect(_stack(rig.changes.last.data), ['/a', '/c', '/d']);
    expect(rig.changes.last.data['stackRevision'], 3);
  });

  // navigation-remove-middle-naming-below-then-push.json
  testWidgets('remove B naming the route below it, A, then push D', (
    tester,
  ) async {
    final rig = await _rig(tester);
    final a = _route('/a');
    final b = _route('/b');
    final c = _route('/c');
    await tester.runAsync(() async {
      await rig.push(a);
      await rig.push(b);
      await rig.push(c);
      final before = rig.changes.length;
      // didRemove reports the route below the removed one. B is not the
      // visible route, so this must not read as a pop back to A.
      await rig.remove(b, a);
      expect(rig.changes, hasLength(before));
      expect(rig.controller.currentRoute, '/c');
      await rig.push(_route('/d'));
    });
    final last = rig.changes.last.data;
    expect(last['navigation'], 'route_push');
    expect(last['fromRoute'], '/c');
    expect(_stack(last), ['/a', '/c', '/d']);
    expect(last['stackRevision'], 3);
  });

  // navigation-remove-bottom-then-push.json
  testWidgets('remove the bottom route A naming the visible route C, then '
      'push D', (tester) async {
    final rig = await _rig(tester);
    final a = _route('/a');
    final c = _route('/c');
    await tester.runAsync(() async {
      await rig.push(a);
      await rig.push(_route('/b'));
      await rig.push(c);
      final before = rig.changes.length;
      await rig.remove(a, c);
      expect(rig.changes, hasLength(before));
      await rig.push(_route('/d'));
    });
    expect(_stack(rig.changes.last.data), ['/b', '/c', '/d']);
    expect(rig.changes.last.data['stackRevision'], 3);
  });

  // navigation-remove-repeated-then-push.json
  testWidgets('remove B, C, B again (all naming the visible D) and an unknown '
      'route with no route, then push E', (tester) async {
    final rig = await _rig(tester);
    final a = _route('/a');
    final b = _route('/b');
    final c = _route('/c');
    final d = _route('/d');
    await tester.runAsync(() async {
      await rig.push(a);
      await rig.push(b);
      await rig.push(c);
      await rig.push(d);
      final before = rig.changes.length;
      await rig.remove(b, d);
      await rig.remove(c, d);
      await rig.remove(b, d); // already gone
      await rig.remove(_route('/never-seen'), null);
      expect(rig.changes, hasLength(before));
      await rig.push(_route('/e'));
    });
    expect(_stack(rig.changes.last.data), ['/a', '/d', '/e']);
    expect(rig.changes.last.data['stackRevision'], 3);
  });

  // navigation-remove-repeated-naming-below-then-push.json
  testWidgets('remove B naming A twice, then push D', (tester) async {
    final rig = await _rig(tester);
    final a = _route('/a');
    final b = _route('/b');
    await tester.runAsync(() async {
      await rig.push(a);
      await rig.push(b);
      await rig.push(_route('/c'));
      final before = rig.changes.length;
      await rig.remove(b, a);
      await rig.remove(b, a); // already gone
      expect(rig.changes, hasLength(before));
      await rig.push(_route('/d'));
    });
    expect(_stack(rig.changes.last.data), ['/a', '/c', '/d']);
    expect(rig.changes.last.data['stackRevision'], 3);
  });

  // navigation-remove-unknown-naming-below-then-push.json
  testWidgets('remove an unknown route naming A changes nothing, then push D', (
    tester,
  ) async {
    final rig = await _rig(tester);
    final a = _route('/a');
    await tester.runAsync(() async {
      await rig.push(a);
      await rig.push(_route('/b'));
      await rig.push(_route('/c'));
      final before = rig.changes.length;
      await rig.remove(_route('/never-seen'), a);
      expect(rig.changes, hasLength(before));
      await rig.push(_route('/d'));
    });
    expect(_stack(rig.changes.last.data), ['/a', '/b', '/c', '/d']);
    expect(rig.changes.last.data['stackRevision'], 4);
  });

  // navigation-remove-invisible.json
  testWidgets('invisible removals drop /home; removing the visible /sheet is '
      'still a visible pop', (tester) async {
    final rig = await _rig(tester);
    final home = _route('/home');
    final pay = _route('/pay');
    final sheet = _route('/sheet');
    await tester.runAsync(() async {
      await rig.push(home);
      await rig.push(pay);
      final before = rig.changes.length;
      await rig.remove(home, pay);
      await rig.remove(_route('/gone'), null);
      expect(rig.changes, hasLength(before));
      await rig.push(sheet);
      await rig.remove(sheet, pay);
    });
    final last = rig.changes.last.data;
    expect(last['navigation'], 'route_remove');
    expect(last['fromRoute'], '/sheet');
    expect(last['route'], '/pay');
    expect(_stack(last), ['/pay']);
    expect(last['stackRevision'], 1);
  });
}
