import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/tugboat.dart';

import '../helpers/replay_coherence_harness.dart';

// BLE-743, at the controller. The engine fixtures
// `interaction-route-settle-window-*` (conformance/engine/scenario) pin the
// same behaviour in the engine; these tests use their viewport (412 x 915) and
// points, and assert the same normalized numbers, so the two implementations
// are tied to one number.
const _viewport = Size(412, 915);

// interaction-route-settle-window-tap: (100, 300).
const _tapPoint = Offset(100, 300);
const _tapXNorm = 0.24271844660194175;
const _tapYNorm = 0.32786885245901637;

// interaction-route-settle-window-swipe: (300, 800) to (300, 400).
const _swipeStart = Offset(300, 800);
const _swipeEnd = Offset(300, 400);
const _swipeXNorm = 0.7281553398058253;
const _swipeStartYNorm = 0.8743169398907104;
const _swipeEndYNorm = 0.4371584699453552;

// interaction-route-settle-window-outside-boundary: (500, 300), right of 412.
const _outsidePoint = Offset(500, 300);

Widget _scene({required Key boundaryKey, Size size = _viewport}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: RepaintBoundary(
            key: boundaryKey,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );

Future<ReplayCoherenceHarness> _mountedHarness(WidgetTester tester) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final harness = ReplayCoherenceHarness(
    settleDelay: const Duration(milliseconds: 1200),
  );
  await tester.pumpWidget(_scene(boundaryKey: harness.boundaryKey));
  await harness.setUp();
  addTearDown(harness.dispose);
  return harness;
}

TugboatEvent _interaction(ReplayCoherenceHarness harness) {
  final interactions = harness.controller.session!.ofType('interaction');
  expect(interactions, hasLength(1));
  return interactions.single;
}

Map<String, Object?> _interactionData(ReplayCoherenceHarness harness) =>
    Map<String, Object?>.from(_interaction(harness).data);

Map<String, Object?>? _payload(Map<String, Object?> data) {
  final payload = data['payload'];
  return payload == null ? null : Map<String, Object?>.from(payload as Map);
}

/// Seeds a frame of `/a` and pushes `/b`: the latest frame is of the old route,
/// and `/b` has no capture yet. Returns the pending navigation.
Future<void> _pushWithOldFrame(ReplayCoherenceHarness harness) {
  harness.seedRouteState(route: '/a');
  return harness.controller.route('route_push', harness.route('/b'));
}

void main() {
  group('interactions in the route-settle window (BLE-743)', () {
    testWidgets('a tap keeps its position and has no beforeFrame', (
      tester,
    ) async {
      final harness = await _mountedHarness(tester);
      final navigation = _pushWithOldFrame(harness);
      await harness.pumpMicrotasks();

      harness.controller.recordPointerDown(_tapPoint);
      harness.controller.recordPointerUp(_tapPoint);
      await harness.flushScheduler();
      await navigation;

      final data = _interactionData(harness);
      expect(data['gesture'], 'tap');
      expect(_payload(data), {
        'position': {'xNorm': _tapXNorm, 'yNorm': _tapYNorm},
      });
      expect(_interaction(harness).beforeFrame, isNull);
    });

    testWidgets('a swipe keeps position, endPosition and delta', (
      tester,
    ) async {
      final harness = await _mountedHarness(tester);
      final navigation = _pushWithOldFrame(harness);
      await harness.pumpMicrotasks();

      await harness.recordClassifiedSwipe(_swipeStart, end: _swipeEnd);
      await harness.flushScheduler();
      await navigation;

      final data = _interactionData(harness);
      expect(data['gesture'], 'swipe');
      final payload = _payload(data)!;
      expect(payload['position'], {
        'xNorm': _swipeXNorm,
        'yNorm': _swipeStartYNorm,
      });
      expect(payload['endPosition'], {
        'xNorm': _swipeXNorm,
        'yNorm': _swipeEndYNorm,
      });
      final delta = payload['delta']! as Map;
      expect(delta['xNorm'], 0);
      expect(delta['yNorm'], closeTo(_swipeEndYNorm - _swipeStartYNorm, 1e-12));
      expect(_interaction(harness).beforeFrame, isNull);
    });

    testWidgets('a tap outside the boundary has no position', (tester) async {
      final harness = await _mountedHarness(tester);
      final navigation = _pushWithOldFrame(harness);
      await harness.pumpMicrotasks();

      harness.controller.recordPointerDown(_outsidePoint);
      harness.controller.recordPointerUp(_outsidePoint);
      await harness.flushScheduler();
      await navigation;

      final data = _interactionData(harness);
      expect(data['gesture'], 'tap');
      expect(data.containsKey('payload'), isFalse);
    });

    // The boundary is mounted but no capture has ever landed: the engine
    // learns the rect only from a capture, so there is no position
    // (`interaction-position-before-any-frame`).
    testWidgets('a tap with no capture yet has no position', (tester) async {
      final harness = await _mountedHarness(tester);
      // The harness lands a first frame on start; drop it to model a session
      // that never captured.
      harness.controller.session!.frames.clear();
      harness.controller.debugSetCurrentRoute('/a');
      final navigation = harness.controller.route(
        'route_push',
        harness.route('/b'),
      );
      await harness.pumpMicrotasks();
      expect(harness.controller.session!.frames, isEmpty);

      harness.controller.recordPointerDown(_tapPoint);
      harness.controller.recordPointerUp(_tapPoint);
      await harness.flushScheduler();
      await navigation;

      final data = _interactionData(harness);
      expect(data['gesture'], 'tap');
      expect(data.containsKey('payload'), isFalse);
    });

    // No boundary is mounted, so the controller knows no rect (the engine's
    // `interaction-position-before-any-frame`).
    testWidgets('a tap before any boundary is known has no position', (
      tester,
    ) async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);
      final navigation = _pushWithOldFrame(harness);
      await harness.pumpMicrotasks();

      harness.controller.recordPointerDown(_tapPoint);
      harness.controller.recordPointerUp(_tapPoint);
      await harness.flushScheduler();
      await navigation;

      final data = _interactionData(harness);
      expect(data['gesture'], 'tap');
      expect(data.containsKey('payload'), isFalse);
    });

    // The latest frame is of the same surface (same route and epoch), but the
    // boundary moved after it: that frame cannot place the pointer, and the
    // boundary does not stand in for it (`generation_mismatch`).
    testWidgets('a frame of another boundary generation gives no position', (
      tester,
    ) async {
      final harness = await _mountedHarness(tester);
      harness.seedRouteState(route: '/a');
      await tester.pumpWidget(
        _scene(boundaryKey: harness.boundaryKey, size: const Size(412, 800)),
      );

      harness.controller.recordPointerDown(_tapPoint);
      harness.controller.recordPointerUp(_tapPoint);
      await harness.flushScheduler();

      final data = _interactionData(harness);
      expect(data['gesture'], 'tap');
      expect(data.containsKey('payload'), isFalse);
    });

    // Control: with a frame of the surface in the same generation the position
    // comes from the frame, as before, and the frame is the before-frame.
    testWidgets('a frame of the same surface still gives position and '
        'beforeFrame', (tester) async {
      final harness = await _mountedHarness(tester);
      final frameId = harness.seedRouteState(route: '/a');

      harness.controller.recordPointerDown(_tapPoint);
      harness.controller.recordPointerUp(_tapPoint);
      await harness.flushScheduler();

      final interaction = harness.controller.session!
          .ofType('interaction')
          .single;
      expect(_payload(Map<String, Object?>.from(interaction.data)), {
        'position': {'xNorm': _tapXNorm, 'yNorm': _tapYNorm},
      });
      expect(interaction.beforeFrame, frameId);
    });
  });
}
