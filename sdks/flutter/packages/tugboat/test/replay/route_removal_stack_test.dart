// An invisible route removal (BLE-739) drops the routes it names from the
// navigator's stack, with no route_change, route epoch or capture. These are
// the Dart twins of conformance/engine/scenario/navigation-remove-*-then-push
// (the scenario runner does not model navigation steps).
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

  Future<void> push(Route<dynamic> route) => controller.route(
    'route_push',
    route,
    navigatorState: navigator,
  );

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
  testWidgets(
    'removing a middle route (didRemove reports the route below it) is '
    'invisible and the route leaves the stack',
    (tester) async {
      final rig = await _rig(tester);
      final a = _route('/a');
      final b = _route('/b');
      final c = _route('/c');
      await tester.runAsync(() async {
        await rig.push(a);
        await rig.push(b);
        await rig.push(c);
        final before = rig.changes.length;
        // Flutter reports the route below the removed one: here /a, which is
        // not the visible route. It must not read as a pop back to /a.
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
    },
  );

  testWidgets('a removal naming the visible route still drops the departing '
      'route', (tester) async {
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

  testWidgets('removing the bottom route (no route below) is invisible', (
    tester,
  ) async {
    final rig = await _rig(tester);
    final a = _route('/a');
    await tester.runAsync(() async {
      await rig.push(a);
      await rig.push(_route('/b'));
      await rig.push(_route('/c'));
      final before = rig.changes.length;
      await rig.remove(a, null);
      expect(rig.changes, hasLength(before));
      await rig.push(_route('/d'));
    });
    expect(_stack(rig.changes.last.data), ['/b', '/c', '/d']);
    expect(rig.changes.last.data['stackRevision'], 3);
  });

  testWidgets('a repeated or unknown removal changes nothing', (tester) async {
    final rig = await _rig(tester);
    final a = _route('/a');
    final b = _route('/b');
    final c = _route('/c');
    await tester.runAsync(() async {
      await rig.push(a);
      await rig.push(b);
      await rig.push(c);
      final before = rig.changes.length;
      await rig.remove(b, a);
      await rig.remove(b, a); // already gone
      await rig.remove(_route('/never-seen'), c); // unknown, names visible
      await rig.remove(_route('/never-seen'), a); // unknown, names a below
      expect(rig.changes, hasLength(before));
      await rig.push(_route('/d'));
    });
    expect(_stack(rig.changes.last.data), ['/a', '/c', '/d']);
    expect(rig.changes.last.data['stackRevision'], 3);
  });

  testWidgets('removing the visible route is still a visible pop', (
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
      await rig.remove(c, b);
    });
    final last = rig.changes.last.data;
    expect(last['navigation'], 'route_remove');
    expect(last['fromRoute'], '/c');
    expect(last['route'], '/b');
    expect(_stack(last), ['/a', '/b']);
    expect(last['stackRevision'], 2);
  });
}
