// route_change `causeOutcome` (BLE-927): the outcome of the claim every live
// navigation runs. These are the Dart twins of
// conformance/engine/scenario/navigation-cause-outcome-*.json and
// navigation-claim-descendant-refused.json, which only the C++ runner runs (the scenario runner does not model navigation steps).
// The other navigation-claim-* twins are in nested_navigator_claim_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/tugboat.dart';

import '../helpers/replay_coherence_harness.dart';

const _window = Duration(milliseconds: 1250);

Future<ReplayCoherenceHarness> _harness() async {
  final harness = ReplayCoherenceHarness(interactionClaimWindow: _window);
  await harness.setUp();
  addTearDown(harness.dispose);
  // Fact time follows the scheduler, so a claim window is measured in it.
  harness.controller.debugElapsedMs = () =>
      harness.scheduler.elapsed.inMilliseconds;
  return harness;
}

Future<Map<String, Object?>> _push(
  ReplayCoherenceHarness harness,
  String name,
) async {
  await harness.controller.route('route_push', harness.route(name));
  await harness.flushScheduler();
  return harness.controller.session!.events
      .lastWhere((e) => e.type == 'route_change' && e.data['route'] == name)
      .data;
}

void _tap(ReplayCoherenceHarness harness, int pointer) {
  harness.controller.recordPointerDown(const Offset(12, 34), pointer: pointer);
  harness.controller.recordPointerUp(const Offset(12, 34), pointer: pointer);
}

void main() {
  // navigation-cause-outcome-none.json
  test('a navigation with no tap has causeOutcome none', () async {
    final harness = await _harness();
    final data = await _push(harness, '/next');
    expect(data['causeOutcome'], 'none');
    expect(data['navigationOrigin'], 'automatic_or_unknown');
    expect(data.containsKey('causeEventId'), isFalse);
  });

  // navigation-cause-outcome-claimed.json
  test('a pointer still down is claimed: causeOutcome claimed', () async {
    final harness = await _harness();
    harness.controller.recordPointerDown(const Offset(12, 34), pointer: 1);
    final data = await _push(harness, '/next');
    harness.controller.recordPointerUp(const Offset(12, 34), pointer: 1);
    expect(data['causeOutcome'], 'claimed');
    expect(data['navigationOrigin'], 'interaction');
    expect(data['interactionAttribution'], 'same_turn');
    expect(data['causeEventId'], isNotNull);
  });

  // navigation-cause-outcome-competing.json
  test('two released taps in their windows compete', () async {
    final harness = await _harness();
    _tap(harness, 1);
    _tap(harness, 2);
    await harness.pumpMicrotasks();
    final data = await _push(harness, '/next');
    expect(data['causeOutcome'], 'competing');
    expect(data['navigationOrigin'], 'automatic_or_unknown');
    expect(data.containsKey('causeEventId'), isFalse);
  });

  // navigation-cause-outcome-window-expired.json (first navigation)
  test('a navigation 100 ms after the claim deadline, once the sweep expired '
      'the tap, has causeOutcome window_expired', () async {
    final harness = await _harness();
    _tap(harness, 1);
    await harness.pumpMicrotasks();
    harness.scheduler.advance(_window + const Duration(milliseconds: 100));
    await harness.pumpMicrotasks();
    final data = await _push(harness, '/late');
    expect(data['causeOutcome'], 'window_expired');
    expect(data['navigationOrigin'], 'automatic_or_unknown');
    expect(data.containsKey('causeEventId'), isFalse);
  });

  // navigation-cause-outcome-window-expired.json (second navigation)
  test('a navigation more than one window after the claim deadline has '
      'causeOutcome none', () async {
    final harness = await _harness();
    _tap(harness, 1);
    await harness.pumpMicrotasks();
    harness.scheduler.advance(_window + const Duration(milliseconds: 1300));
    await harness.pumpMicrotasks();
    final data = await _push(harness, '/later');
    expect(data['causeOutcome'], 'none');
  });

  test('a zero claim window never reports window_expired', () async {
    final harness = ReplayCoherenceHarness();
    await harness.setUp();
    addTearDown(harness.dispose);
    _tap(harness, 1);
    await harness.pumpMicrotasks();
    harness.scheduler.advance(const Duration(milliseconds: 100));
    await harness.pumpMicrotasks();
    final data = await _push(harness, '/next');
    expect(data['causeOutcome'], 'none');
  });

  // navigation-claim-descendant-refused.json
  testWidgets('a tap on the root navigator does not claim a nested '
      'navigator\'s push (a descendant): navigator_mismatch', (tester) async {
    final rootKey = GlobalKey();
    final rootNavigator = GlobalKey<NavigatorState>();
    final innerNavigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: rootNavigator,
        home: RepaintBoundary(
          key: rootKey,
          child: SizedBox(
            width: 390,
            height: 844,
            child: Navigator(
              key: innerNavigator,
              onGenerateRoute: (settings) => PageRouteBuilder<void>(
                settings: settings,
                pageBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    );
    final controller = TugboatReplayController(
      config: const TugboatReplayConfig(
        enabled: true,
        settleDelay: Duration.zero,
        interactionClaimWindow: _window,
        enableGlobalPointerCapture: false,
        capturePixelRatio: 1.0,
      ),
      boundaryKey: rootKey,
    );
    controller.debugExecuteCapture =
        ({required trigger, required force}) async =>
            controller.debugSeedFrame(trigger: trigger);
    controller.start(const Size(390, 844), 'test');
    addTearDown(controller.dispose);

    PageRoute<void> route(String name) => PageRouteBuilder<void>(
      settings: RouteSettings(name: name),
      transitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    Map<String, Object?> change(String name) => controller.session!.events
        .lastWhere((e) => e.type == 'route_change' && e.data['route'] == name)
        .data;

    await tester.runAsync(() async {
      await controller.route(
        'route_push',
        route('/home'),
        navigatorState: rootNavigator.currentState,
      );
      controller.recordPointerDown(const Offset(100, 200), pointer: 1);
      await controller.route(
        'route_push',
        route('/tab'),
        navigatorState: innerNavigator.currentState,
      );
      controller.recordPointerUp(const Offset(100, 200), pointer: 1);
    });

    expect(change('/home')['causeOutcome'], 'none');
    final tab = change('/tab');
    expect(tab['causeOutcome'], 'navigator_mismatch');
    expect(tab['navigationOrigin'], 'automatic_or_unknown');
    expect(tab.containsKey('causeEventId'), isFalse);
  });
}
