import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/collector_mapper.dart';
import 'package:tugboat/src/memory_sampling.dart';
import 'package:tugboat/src/orientation_capture.dart';
import 'package:tugboat/tugboat.dart';

import 'helpers/widget_capture_wait.dart';

const _portrait = Size(400, 800);
const _landscape = Size(800, 400);

const _config = TugboatReplayConfig(
  enabled: true,
  screenshotMaskLevel: TugboatScreenshotMaskLevel.explicitOnly,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  enableGlobalPointerCapture: false,
  capturePixelRatio: 1.0,
);

List<TugboatEvent> _events(String type) => TugboatReplay
    .controller!
    .session!
    .events
    .where((event) => event.type == type)
    .toList();

List<Object?> _triggers() => [
  for (final event in _events('memory_sample')) event.data['trigger'],
];

Future<void> _pumpApp(WidgetTester tester, TugboatReplayConfig config) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = _portrait * 2;
  addTearDown(tester.view.reset);
  TugboatReplay.debugConfigureControllerForTest = (controller) {
    controller.debugExecuteCapture =
        ({required trigger, required force}) async =>
            controller.debugSeedFrame(trigger: trigger);
  };
  addTearDown(TugboatReplay.resetForTest);
  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [TugboatReplay.navigatorObserver],
      builder: (context, child) =>
          TugboatReplay.wrapApp(config: config, child: child!),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/details'),
              builder: (_) => const Text('Details'),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    ),
  );
  for (var i = 0; i < 40 && TugboatReplay.controller?.session == null; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  await waitForTugboatCaptureWork(tester);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  group('OrientationCapture', () {
    late Size? size;
    late int now;
    late List<(Orientation, Orientation, Size, int)> changes;
    late OrientationCapture capture;

    setUp(() {
      size = _portrait;
      now = 0;
      changes = [];
      capture = OrientationCapture(
        readScreenSize: () => size,
        nowMs: () => now,
        onChange:
            ({
              required previous,
              required orientation,
              required screenSize,
              required changedAtMs,
            }) => changes.add((previous, orientation, screenSize, changedAtMs)),
      )..install();
    });

    testWidgets('reports a flip once, at the time it was first seen', (
      tester,
    ) async {
      now = 100;
      size = const Size(700, 600);
      capture.handleMetricsChange();
      await tester.pump(const Duration(milliseconds: 200));
      now = 300;
      size = _landscape;
      capture.handleMetricsChange();
      await tester.pump(const Duration(milliseconds: 299));
      expect(changes, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(changes, [
        (Orientation.portrait, Orientation.landscape, _landscape, 100),
      ]);
    });

    testWidgets('ignores resizes that keep the orientation and undone flips', (
      tester,
    ) async {
      size = const Size(400, 500);
      capture.handleMetricsChange();
      size = _landscape;
      capture.handleMetricsChange();
      size = _portrait;
      capture.handleMetricsChange();
      size = Size.zero;
      capture.handleMetricsChange();
      await tester.pump(const Duration(seconds: 1));
      expect(changes, isEmpty);
    });

    testWidgets('ignores background flips but reports one still in place', (
      tester,
    ) async {
      size = _landscape;
      capture.handleMetricsChange();
      capture.pause();
      capture.handleMetricsChange();
      await tester.pump(const Duration(seconds: 1));
      expect(changes, isEmpty);

      capture.resume();
      await tester.pump(const Duration(milliseconds: 300));
      expect(changes, hasLength(1));
    });

    testWidgets('dispose cancels a pending flip', (tester) async {
      size = _landscape;
      capture.handleMetricsChange();
      capture.dispose();
      await tester.pump(const Duration(seconds: 1));
      expect(changes, isEmpty);
    });
  });

  group('MemorySampler', () {
    testWidgets('samples on the interval until stopped', (tester) async {
      final triggers = <TugboatMemorySampleTrigger>[];
      final sampler = MemorySampler(
        interval: const Duration(seconds: 10),
        onSample: (trigger, _) => triggers.add(trigger),
      )..start();
      await tester.pump(const Duration(seconds: 20));
      sampler.stop();
      await tester.pump(const Duration(seconds: 20));
      expect(triggers, [
        TugboatMemorySampleTrigger.interval,
        TugboatMemorySampleTrigger.interval,
      ]);
    });

    test('raises an interval below the minimum', () {
      final sampler = MemorySampler(
        interval: Duration.zero,
        onSample: (_, _) {},
      );
      expect(sampler.interval, MemorySampler.minInterval);
    });

    test('a failed reading gives no sample and does not throw', () {
      MemorySampler(
        interval: const Duration(seconds: 10),
        read: () => throw const FormatException('unavailable'),
        onSample: (_, _) => fail('no reading to report'),
      ).sample(TugboatMemorySampleTrigger.interval);
    });
  });

  testWidgets('a rotation records one orientation_changed event', (
    tester,
  ) async {
    await _pumpApp(tester, _config);
    tester.view.physicalSize = _landscape * 2;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final event = _events('orientation_changed').single;
    expect(event.stream, TugboatEventStream.evidence);
    expect(event.data, {
      'previousOrientation': 'portrait',
      'orientation': 'landscape',
      'screenSize': {'width': 800.0, 'height': 400.0},
      'route': '/',
    });
    expect(_events('memory_sample'), isEmpty, reason: 'off by default');
    await _unmount(tester);
  });

  testWidgets('captureOrientationChanges false records nothing', (
    tester,
  ) async {
    await _pumpApp(tester, _config.copyWith(captureOrientationChanges: false));
    tester.view.physicalSize = _landscape * 2;
    await tester.pump(const Duration(seconds: 1));
    expect(_events('orientation_changed'), isEmpty);
    await _unmount(tester);
  });

  testWidgets('memory is sampled at start, on routes, lifecycle and interval', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      _config.copyWith(
        captureMemorySamples: true,
        memorySampleInterval: const Duration(seconds: 10),
      ),
    );
    expect(_triggers(), ['session_start', 'route_change']);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await waitForTugboatCaptureWork(tester);
    expect(_triggers().skip(2), ['route_change']);
    final event = _events('memory_sample').last;
    expect(event.stream, TugboatEventStream.evidence);
    expect(event.data.keys, ['trigger', 'rssBytes', 'maxRssBytes', 'route']);
    expect(
      event.data['rssBytes'],
      isA<int>().having((v) => v, 'v', isPositive),
    );
    expect(event.data['route'], '/details');

    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 30));
    expect(_triggers().skip(3), ['app_backgrounded'], reason: 'timer stopped');

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 10));
    expect(_triggers().skip(4), ['app_foregrounded', 'interval']);
    await waitForTugboatCaptureWork(tester);

    await TugboatReplay.controller!.endSession();
    final count = _triggers().length;
    await tester.pump(const Duration(seconds: 30));
    expect(_triggers(), hasLength(count), reason: 'session ended');
    await _unmount(tester);
  });

  test('the collector envelope keeps the payload as evidence', () {
    const data = {'trigger': 'interval', 'rssBytes': 1, 'maxRssBytes': 2};
    final mapped = mapTugboatEventToCollectorEvent(
      event: const TugboatEvent(
        id: 'event-1',
        atMs: 5,
        type: 'memory_sample',
        stream: TugboatEventStream.evidence,
        data: data,
      ),
      sessionStartedAt: DateTime.utc(2026),
      collectorConfig: const TugboatCollectorConfig(
        baseUrl: 'https://collector.example.com',
        apiKey: 'key',
        appInfo: TugboatCollectorAppInfo(
          name: 'App',
          version: '1',
          buildNumber: '1',
          installationId: 'install',
          appId: 'com.example.app',
        ),
        deviceInfo: TugboatCollectorDeviceInfo(
          id: 'd',
          platform: 'android',
          osVersion: '15',
          screenSize: TugboatCollectorScreenSize(width: 1, height: 1),
          screenDensity: 1,
          screenDpi: 1,
          screenPixelDensity: 1,
        ),
        ipInfo: TugboatCollectorIpInfo(ip: '127.0.0.1'),
        locale: TugboatCollectorLocaleInfo(
          language: 'en',
          country: 'US',
          timezone: 'UTC',
        ),
      ),
    );
    expect(mapped['eventType'], 'memory_sample');
    expect(mapped['stream'], 'evidence');
    expect(mapped['enrichmentCandidate'], false);
    expect(mapped['payload'], data);
  });
}
