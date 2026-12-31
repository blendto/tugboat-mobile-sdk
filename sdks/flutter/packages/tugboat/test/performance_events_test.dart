import 'dart:ui' show FrameTiming;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/app_start.dart';
import 'package:tugboat/src/frame_timing.dart';
import 'package:tugboat/tugboat.dart';

/// A frame with 1 ms of vsync overhead and no gap between build and raster.
FrameTiming _frame(
  int buildStartUs, {
  int buildUs = 2000,
  int rasterUs = 3000,
  int rasterFinishWallUs = 0,
}) => FrameTiming(
  vsyncStart: buildStartUs - 1000,
  buildStart: buildStartUs,
  buildFinish: buildStartUs + buildUs,
  rasterStart: buildStartUs + buildUs,
  rasterFinish: buildStartUs + buildUs + rasterUs,
  rasterFinishWallTime: rasterFinishWallUs,
);

/// Reports [timings] as the engine does.
void _report(WidgetTester tester, List<FrameTiming> timings) =>
    tester.binding.platformDispatcher.onReportTimings?.call(timings);

List<TugboatEvent> _events(String type) => TugboatReplay
    .controller!
    .session!
    .events
    .where((event) => event.type == type)
    .toList();

int _count(Object? stats, int bucket) =>
    ((stats! as Map)['buckets'] as List)[bucket] as int;

/// The tracker's result, without waiting in real time for a missing one.
Future<Map<String, Object?>?> _take(WidgetTester tester) async {
  Map<String, Object?>? result;
  TugboatColdStartTracker.instance.take()?.then((data) => result = data);
  await tester.pump();
  return result;
}

const _config = TugboatReplayConfig(
  enabled: true,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  enableGlobalPointerCapture: false,
  capturePixelRatio: 1,
);

Future<void> _pumpApp(
  WidgetTester tester, {
  TugboatReplayConfig config = _config,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [TugboatReplay.navigatorObserver],
      builder: (context, child) =>
          TugboatReplay.wrapApp(config: config, child: child!),
      routes: {
        '/': (_) => const Scaffold(body: Text('home')),
        '/details': (_) => const Scaffold(body: Text('details')),
      },
    ),
  );
  await tester.pump();
  await tester.pump();
  expect(TugboatReplay.controller?.session, isNotNull);
}

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

const _toBackground = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];

void main() {
  setUp(() {
    TugboatReplay.debugConfigureControllerForTest = (controller) {
      controller.debugExecuteCapture =
          ({required trigger, required force}) async =>
              controller.debugSeedFrame(trigger: trigger);
    };
  });
  tearDown(TugboatReplay.resetForTest);

  group('frame timing recorder', () {
    late List<Map<String, Object?>> emitted;
    late int nowUs;
    late TugboatFrameTimingRecorder recorder;

    void setUpRecorder() {
      emitted = [];
      nowUs = 1000000;
      recorder = TugboatFrameTimingRecorder(
        emit: emitted.add,
        nowUs: () => nowUs,
      );
      addTearDown(recorder.stop);
    }

    testWidgets('aggregates raw durations, buckets and the slowest frame', (
      tester,
    ) async {
      setUpRecorder();
      recorder.begin(atMs: 500, route: '/feed');
      _report(tester, [
        _frame(1100000, buildUs: 4000, rasterUs: 4001),
        _frame(1200000, buildUs: 40000, rasterUs: 2000000),
        _frame(1300000),
      ]);
      expect(emitted, isEmpty);

      recorder.end();

      final data = emitted.single;
      expect(data['route'], '/feed');
      expect(data['reason'], 'session_end');
      expect(data['frameCount'], 3);
      // Frame clock 1000000 is atMs 500.
      expect(data['startAtMs'], 600);
      expect(data['endAtMs'], 805);
      expect(data['refreshRateHz'], greaterThan(0));
      expect(data['bucketBoundsUs'], tugboatFrameBucketBoundsUs);
      final build = data['build']! as Map;
      expect(build['sumUs'], 46000);
      expect(build['maxUs'], 40000);
      expect(
        build['buckets'],
        hasLength(tugboatFrameBucketBoundsUs.length + 1),
      );
      // A bound belongs to its own bucket.
      expect(_count(build, 0), 2);
      expect(_count(data['raster'], 0), 1);
      expect(_count(data['raster'], 1), 1);
      expect(_count(data['raster'], tugboatFrameBucketBoundsUs.length), 1);
      expect(data['worstFrame'], {
        'atMs': 700,
        'buildUs': 40000,
        'rasterUs': 2000000,
        'vsyncOverheadUs': 1000,
        'totalUs': 2041000,
      });
    });

    testWidgets('a late batch is split at the time the route changed', (
      tester,
    ) async {
      setUpRecorder();
      recorder.begin(atMs: 0, route: '/a');
      nowUs = 1500000;
      recorder.routeChanged('/b');
      nowUs = 1600000;
      recorder.routeChanged('/c');
      _report(tester, [
        _frame(1100000),
        _frame(1499999),
        _frame(1500000),
        _frame(1700000),
      ]);
      recorder.flush(TugboatFrameWindowReason.appBackgrounded);

      expect(emitted.map((e) => [e['route'], e['reason'], e['frameCount']]), [
        ['/a', 'route_change', 2],
        ['/b', 'route_change', 1],
        ['/c', 'app_backgrounded', 1],
      ]);
    });

    testWidgets('sends nothing while the screen stays, then restarts at zero', (
      tester,
    ) async {
      setUpRecorder();
      recorder.begin(atMs: 0, route: '/a');
      // An hour of a looping animation, one frame a second.
      for (var second = 0; second < 3600; second++) {
        _report(tester, [_frame(1000000 + second * 1000000, buildUs: 9000)]);
      }
      expect(emitted, isEmpty);

      recorder.flush(TugboatFrameWindowReason.appBackgrounded);
      expect(emitted.single['frameCount'], 3600);
      _report(tester, [_frame(3700000000)]);
      recorder.end();
      expect(emitted.last['frameCount'], 1);
      expect((emitted.last['build']! as Map)['maxUs'], 2000);
    });

    testWidgets('ignores frames before begin and after stop', (tester) async {
      setUpRecorder();
      recorder.begin(atMs: 0);
      _report(tester, [_frame(999999)]);
      recorder.end();
      expect(emitted, isEmpty);
      _report(tester, [_frame(1100000)]);
      recorder.flush(TugboatFrameWindowReason.appBackgrounded);
      expect(emitted, isEmpty);
    });
  });

  testWidgets(
    'frame_timing is recorded per route and before app_backgrounded',
    (tester) async {
      await _pumpApp(tester);
      final onHome = tugboatFrameClockUs();
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .pushNamed('/details')
          .ignore();
      await tester.pumpAndSettle();
      final onDetails = tugboatFrameClockUs();

      _report(tester, [
        _frame(onHome),
        _frame(onDetails),
        _frame(onDetails + 9),
      ]);
      _lifecycle(tester, _toBackground);

      final frames = _events('frame_timing');
      expect(frames.map((e) => [e.data['route'], e.data['frameCount']]), [
        ['/', 1],
        ['/details', 2],
      ]);
      expect(frames.first.stream, TugboatEventStream.evidence);
      final types = TugboatReplay.controller!.session!.events
          .map((e) => e.type)
          .toList();
      expect(
        types.lastIndexOf('frame_timing'),
        lessThan(types.indexOf('app_backgrounded')),
      );
      _lifecycle(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('a frame reported after the background flush counts in the next '
      'window', (tester) async {
    await _pumpApp(tester);
    _report(tester, [_frame(tugboatFrameClockUs())]);
    _lifecycle(tester, [AppLifecycleState.inactive]);
    // Drawn before the app is hidden, reported by the engine afterwards.
    final late = _frame(tugboatFrameClockUs());
    _lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.paused]);
    expect(_events('frame_timing'), hasLength(1));
    _report(tester, [late]);

    // Flutter passes through hidden again on the way back.
    _lifecycle(tester, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(_events('frame_timing'), hasLength(1));

    _report(tester, [_frame(tugboatFrameClockUs())]);
    _lifecycle(tester, _toBackground);
    expect(
      _events(
        'frame_timing',
      ).map((e) => [e.data['reason'], e.data['frameCount']]),
      [
        ['app_backgrounded', 1],
        ['app_backgrounded', 2],
      ],
    );

    // Back to the background without a resume in between: still a new window.
    _lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.inactive]);
    _report(tester, [_frame(tugboatFrameClockUs())]);
    _lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.paused]);
    expect(_events('frame_timing'), hasLength(3));
    _lifecycle(tester, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await tester.pumpAndSettle();
  });

  testWidgets('session end records the last window before session_end', (
    tester,
  ) async {
    await _pumpApp(tester);
    final session = TugboatReplay.controller!.session!;
    _report(tester, [_frame(tugboatFrameClockUs())]);
    await TugboatReplay.controller!.endSession();
    expect(session.events.map((e) => e.type).toList().reversed.take(2), [
      'session_end',
      'frame_timing',
    ]);
  });

  final endings = <String, Future<void> Function(WidgetTester)>{
    'deactivate()': (_) async => TugboatReplay.deactivate(),
    'disabled = true': (_) async => TugboatReplay.disabled = true,
    'a new activation': (_) async =>
        TugboatReplay.activate(activationRequestId: 'next'),
    'unmounting': (tester) => tester.pumpWidget(const SizedBox()),
    'the detached state': (tester) async =>
        _lifecycle(tester, [..._toBackground, AppLifecycleState.detached]),
  };
  for (final MapEntry(key: name, value: end) in endings.entries) {
    testWidgets('$name records the last frame_timing window once', (
      tester,
    ) async {
      await _pumpApp(tester);
      final session = TugboatReplay.controller!.session!;
      // The detached path enters the background first, which closes its window.
      final reason = name == 'the detached state'
          ? 'app_backgrounded'
          : 'session_end';
      _report(tester, [_frame(tugboatFrameClockUs())]);

      await end(tester);
      await tester.pump();
      await tester.pump();

      final types = session.events.map((e) => e.type).toList();
      final windows = session.events.where((e) => e.type == 'frame_timing');
      expect(windows.map((e) => [e.data['reason'], e.data['frameCount']]), [
        [reason, 1],
      ]);
      expect(types.where((type) => type == 'session_end'), hasLength(1));
      expect(
        types.indexOf('frame_timing'),
        lessThan(types.indexOf('session_end')),
      );
    });
  }

  testWidgets('deactivate() still fences evidence in the same turn', (
    tester,
  ) async {
    await _pumpApp(tester);
    final session = TugboatReplay.controller!.session!;
    _report(tester, [_frame(tugboatFrameClockUs())]);

    TugboatReplay.deactivate();

    expect(session.events.last.type, 'frame_timing');
    expect(TugboatReplay.isAcceptingEvidence, isFalse);
    expect(TugboatReplay.controller!.acceptingEvidence, isFalse);
  });

  group('cold start', () {
    testWidgets('runs from the process start to the first frame, once', (
      tester,
    ) async {
      TugboatColdStartTracker.debugFirstFrameRasterized = false;
      TugboatColdStartTracker.debugProcessStart = () async =>
          (epochUs: 5000000, prewarmed: false);
      final tracker = TugboatColdStartTracker.instance..arm();
      final now = tugboatFrameClockUs();
      _report(tester, [
        _frame(now, rasterFinishWallUs: 5000000 + 60000000),
        _frame(now + 1000000, rasterFinishWallUs: 5000000 + 61000000),
      ]);

      final data = await _take(tester);
      expect(data, {
        'kind': 'cold',
        'startPoint': 'process_start',
        'endPoint': 'first_frame_rasterized',
        'durationMs': 60000,
        'sdkInitToFirstFrameMs': isA<int>(),
      });
      expect(data!['sdkInitToFirstFrameMs'], lessThan(60000));
      expect(tracker.take(), isNull);
    });

    testWidgets('says sdk_init when the process start is unknown', (
      tester,
    ) async {
      TugboatColdStartTracker.debugFirstFrameRasterized = false;
      TugboatColdStartTracker.debugProcessStart = () async =>
          throw StateError('no platform');
      TugboatColdStartTracker.instance.arm();
      // The failure comes before the first frame and stays inside the SDK.
      await tester.pump();
      _report(tester, [_frame(tugboatFrameClockUs())]);
      final data = (await _take(tester))!;
      expect(data['startPoint'], 'sdk_init');
      expect(data['durationMs'], data['sdkInitToFirstFrameMs']);
    });

    testWidgets('is an app_start event of the first session', (tester) async {
      TugboatColdStartTracker.debugFirstFrameRasterized = false;
      TugboatColdStartTracker.debugProcessStart = () async =>
          (epochUs: 5000000, prewarmed: true);
      await _pumpApp(tester);
      _report(tester, [
        _frame(tugboatFrameClockUs(), rasterFinishWallUs: 5000000 + 60000000),
      ]);
      await tester.pump();
      final event = _events('app_start').single;
      expect(event.stream, TugboatEventStream.evidence);
      expect(event.data['kind'], 'cold');
      expect(event.data['durationMs'], 60000);
      expect(event.data['prewarmed'], isTrue);
      expect(event.data['route'], '/');
    });
  });

  group('SDK started after the first frame', () {
    /// The registrant's observer sees the first frame before the SDK is used.
    Future<void> drawFirstFrame(WidgetTester tester) async {
      TugboatColdStartTracker.debugFirstFrameRasterized = false;
      TugboatFirstFrameObserver.registerWith();
      await tester.pump(Duration.zero);
      final now = tugboatFrameClockUs();
      _report(tester, [_frame(now, rasterFinishWallUs: 5000000 + 60000000)]);
      TugboatColdStartTracker.debugFirstFrameRasterized = true;
      while (tugboatFrameClockUs() < now + 10000) {}
      // Later frames are not the first one.
      _report(tester, [
        _frame(now + 9000000, rasterFinishWallUs: 5000000 + 69000000),
      ]);
    }

    testWidgets('still records the cold start, once', (tester) async {
      TugboatColdStartTracker.debugProcessStart = () async =>
          (epochUs: 5000000, prewarmed: false);
      await drawFirstFrame(tester);
      await _pumpApp(tester);
      await tester.pump();
      expect(_events('app_start').single.data, {
        'kind': 'cold',
        'startPoint': 'process_start',
        'endPoint': 'first_frame_rasterized',
        'durationMs': 60000,
        'route': '/',
      });
      expect(TugboatColdStartTracker.instance.take(), isNull);
    });

    testWidgets('also when a mounted gate is enabled later', (tester) async {
      TugboatColdStartTracker.debugProcessStart = () async =>
          (epochUs: 5000000, prewarmed: false);
      await drawFirstFrame(tester);
      Widget app({required bool enabled}) => MaterialApp(
        navigatorObservers: [TugboatReplay.navigatorObserver],
        builder: (context, child) => TugboatReplay.wrapApp(
          config: _config.copyWith(enabled: enabled),
          child: child!,
        ),
        home: const SizedBox(),
      );
      await tester.pumpWidget(app(enabled: false));
      expect(TugboatReplay.controller, isNull);
      await tester.pumpWidget(app(enabled: true));
      await tester.pumpAndSettle();
      await tester.pump();
      expect(_events('app_start').single.data['durationMs'], 60000);
    });

    testWidgets('records nothing when the process start is unknown', (
      tester,
    ) async {
      TugboatColdStartTracker.debugProcessStart = () async => null;
      await drawFirstFrame(tester);
      await _pumpApp(tester);
      await tester.pump();
      expect(_events('app_start'), isEmpty);
    });

    testWidgets('records nothing when nobody saw the first frame', (
      tester,
    ) async {
      TugboatColdStartTracker.debugFirstFrameRasterized = true;
      await _pumpApp(tester);
      _report(tester, [_frame(tugboatFrameClockUs())]);
      await tester.pump();
      expect(_events('app_start'), isEmpty);
    });
  });

  testWidgets('warm start runs from resumed to the next built frame', (
    tester,
  ) async {
    await _pumpApp(tester);
    _lifecycle(tester, _toBackground);
    _lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.inactive]);
    final foreground = tugboatFrameClockUs();
    // A frame can be drawn while still inactive.
    _report(tester, [_frame(foreground, rasterUs: 100000)]);
    expect(_events('app_start'), isEmpty);
    _lifecycle(tester, [AppLifecycleState.resumed]);
    expect(tester.binding.hasScheduledFrame, isTrue);
    final resumed = tugboatFrameClockUs();
    _report(tester, [
      _frame(resumed + 5000, rasterUs: 400000),
      _frame(resumed + 900000),
    ]);

    final data = _events('app_start').single.data;
    expect(data['kind'], 'warm');
    expect(data['startPoint'], 'app_resumed');
    expect(data['endPoint'], 'first_frame_rasterized');
    expect(data['durationMs'], inInclusiveRange(407, 500));
    expect(data['foregroundToFirstFrameMs'], inInclusiveRange(102, 200));
    expect(data['route'], '/');
    await tester.pumpAndSettle();
  });

  testWidgets('warm start: both durations end at the same frame when none was '
      'drawn before resumed', (tester) async {
    await _pumpApp(tester);
    _lifecycle(tester, _toBackground);
    final before = tugboatFrameClockUs();
    _lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.inactive]);
    // iOS reports resumed only after its foreground animation.
    while (tugboatFrameClockUs() - before < 50000) {}
    _lifecycle(tester, [AppLifecycleState.resumed]);
    _report(tester, [_frame(tugboatFrameClockUs())]);

    final data = _events('app_start').single.data;
    final sinceForeground = data['foregroundToFirstFrameMs']! as int;
    expect(
      sinceForeground - (data['durationMs']! as int),
      inInclusiveRange(45, 100),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('an inactive spell without background is no warm start', (
    tester,
  ) async {
    await _pumpApp(tester);
    _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
    _report(tester, [_frame(tugboatFrameClockUs() + 1000)]);
    expect(_events('app_start'), isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('both flags off record nothing', (tester) async {
    TugboatColdStartTracker.debugFirstFrameRasterized = false;
    await _pumpApp(
      tester,
      config: _config.copyWith(
        captureFrameTiming: false,
        captureAppStart: false,
      ),
    );
    _lifecycle(tester, _toBackground);
    _lifecycle(tester, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    _report(tester, [_frame(tugboatFrameClockUs() + 1000)]);
    await tester.pumpAndSettle();
    expect(TugboatColdStartTracker.instance.take(), isNull);
    expect(_events('app_start'), isEmpty);
    expect(_events('frame_timing'), isEmpty);
  });

  testWidgets('a dormant SDK does not wait for the first frame', (
    tester,
  ) async {
    TugboatColdStartTracker.debugFirstFrameRasterized = false;
    await tester.pumpWidget(
      TugboatReplay.wrapApp(
        config: const TugboatReplayConfig(enabled: false),
        child: const SizedBox(),
      ),
    );
    expect(TugboatColdStartTracker.instance.take(), isNull);
  });
}
