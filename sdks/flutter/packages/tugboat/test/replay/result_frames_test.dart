import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/tugboat.dart';

import '../helpers/replay_coherence_harness.dart';

// BLE-782, at the controller. The engine fixtures `result-frame-*`
// (conformance/engine/scenario) pin the same rule in the engine, with the same
// times relative to the release: a call starting 150 ms after the release and
// finishing 450 ms after it, a 300 ms quiet window, a 1000 ms cause window and
// a 10 s maximum wait.

const _releaseMs = 1050;

class _Clock {
  int nowMs = 1000;
}

Future<(ReplayCoherenceHarness, _Clock)> _harness({bool on = true}) async {
  final harness = ReplayCoherenceHarness(captureResultFrames: on);
  await harness.setUp();
  addTearDown(harness.dispose);
  final clock = _Clock();
  harness.controller.debugElapsedMs = () => clock.nowMs;
  return (harness, clock);
}

/// Taps at 1000 ms, releases at [_releaseMs] and publishes the interaction.
Future<TugboatEvent> _tap(ReplayCoherenceHarness harness, _Clock clock) async {
  clock.nowMs = 1000;
  harness.controller.recordPointerDown(const Offset(100, 200));
  clock.nowMs = _releaseMs;
  harness.controller.recordPointerUp(const Offset(100, 200));
  await harness.pumpQueueWork();
  return _events(harness, 'interaction').single;
}

/// One call from [startMs] to [endMs] on the controller clock.
void _call(
  ReplayCoherenceHarness harness,
  _Clock clock, {
  required int startMs,
  required int endMs,
  String route = '/v1/otp',
  int statusCode = 422,
}) {
  clock.nowMs = startMs;
  final call = harness.controller.beginNetworkCall(
    method: 'POST',
    route: route,
  );
  clock.nowMs = endMs;
  call.complete(statusCode: statusCode);
}

List<TugboatEvent> _events(ReplayCoherenceHarness harness, String type) =>
    harness.controller.session!.ofType(type);

Future<void> _quiet(ReplayCoherenceHarness harness, _Clock clock) async {
  clock.nowMs += 300;
  harness.scheduler.advance(const Duration(milliseconds: 300));
  await harness.pumpQueueWork();
}

void main() {
  group('result frames (BLE-782)', () {
    test(
      'are off by default: a call after a tap is recorded as before',
      () async {
        expect(const TugboatReplayConfig().captureResultFrames, isFalse);
        final (harness, clock) = await _harness(on: false);
        await _tap(harness, clock);

        _call(
          harness,
          clock,
          startMs: _releaseMs + 150,
          endMs: _releaseMs + 450,
        );
        await _quiet(harness, clock);

        final call = _events(harness, 'network_call').single;
        expect(call.relatedEventId, isNull);
        expect(call.afterFrame, isNull);
        expect(
          harness.capturer.triggers,
          isNot(contains(TugboatFrameTrigger.result)),
        );
      },
    );

    test(
      'a caused call waits for one result frame and links to the tap',
      () async {
        final (harness, clock) = await _harness();
        final tap = await _tap(harness, clock);

        _call(
          harness,
          clock,
          startMs: _releaseMs + 150,
          endMs: _releaseMs + 450,
        );
        await harness.pumpQueueWork();
        expect(_events(harness, 'network_call'), isEmpty, reason: 'held');

        await _quiet(harness, clock);

        expect(
          harness.capturer.triggers.where(
            (t) => t == TugboatFrameTrigger.result,
          ),
          hasLength(1),
        );
        final frame = harness.controller.session!.frames.last;
        expect(frame.trigger, TugboatFrameTrigger.result);
        final call = _events(harness, 'network_call').single;
        expect(call.relatedEventId, tap.id);
        expect(call.afterFrame, frame.id);
        expect(call.atMs, _releaseMs + 450, reason: 'atMs stays the finish');
      },
    );

    test(
      'caused calls coalesce into one frame; a late call is not caused',
      () async {
        final (harness, clock) = await _harness();
        final tap = await _tap(harness, clock);

        _call(
          harness,
          clock,
          startMs: _releaseMs + 10,
          endMs: _releaseMs + 250,
        );
        _call(
          harness,
          clock,
          startMs: _releaseMs + 350,
          endMs: _releaseMs + 450,
        );
        await _quiet(harness, clock);
        _call(
          harness,
          clock,
          startMs: _releaseMs + 1250,
          endMs: _releaseMs + 1350,
        );

        final calls = _events(harness, 'network_call');
        expect(calls, hasLength(3));
        final frame = harness.controller.session!.frames.last;
        expect(frame.trigger, TugboatFrameTrigger.result);
        expect(calls.map((c) => c.atMs), [
          _releaseMs + 250,
          _releaseMs + 450,
          _releaseMs + 1350,
        ]);
        for (final caused in calls.take(2)) {
          expect(caused.relatedEventId, tap.id);
          expect(caused.afterFrame, frame.id);
        }
        expect(calls.last.relatedEventId, isNull);
        expect(calls.last.afterFrame, isNull);
      },
    );

    test('a pointer-down records the held call without a frame', () async {
      final (harness, clock) = await _harness();
      final tap = await _tap(harness, clock);

      _call(harness, clock, startMs: _releaseMs + 150, endMs: _releaseMs + 450);
      clock.nowMs = _releaseMs + 550;
      harness.controller.recordPointerDown(const Offset(50, 60), pointer: 2);

      final call = _events(harness, 'network_call').single;
      expect(call.relatedEventId, tap.id);
      expect(call.afterFrame, isNull);
      await _quiet(harness, clock);
      expect(
        harness.capturer.triggers,
        isNot(contains(TugboatFrameTrigger.result)),
      );
    });

    test(
      'going to the background records the held call without a frame',
      () async {
        final (harness, clock) = await _harness();
        final tap = await _tap(harness, clock);

        _call(
          harness,
          clock,
          startMs: _releaseMs + 150,
          endMs: _releaseMs + 450,
        );
        clock.nowMs = _releaseMs + 560;
        harness.controller.recordAppLifecycleState(AppLifecycleState.paused);

        final call = _events(harness, 'network_call').single;
        expect(call.relatedEventId, tap.id);
        expect(call.afterFrame, isNull);
      },
    );

    test(
      'a call finishing after the maximum wait is recorded at once',
      () async {
        final (harness, clock) = await _harness();
        final tap = await _tap(harness, clock);

        _call(
          harness,
          clock,
          startMs: _releaseMs + 150,
          endMs: _releaseMs + 10150,
        );

        final call = _events(harness, 'network_call').single;
        expect(call.relatedEventId, tap.id);
        expect(call.afterFrame, isNull);
        await _quiet(harness, clock);
        expect(
          harness.capturer.triggers,
          isNot(contains(TugboatFrameTrigger.result)),
        );
      },
    );
  });
}
