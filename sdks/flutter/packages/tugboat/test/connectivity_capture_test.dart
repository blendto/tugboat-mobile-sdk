import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/tugboat.dart';

const _methods = MethodChannel('dev.fluttercommunity.plus/connectivity');
const _updates = EventChannel('dev.fluttercommunity.plus/connectivity_status');

const _config = TugboatReplayConfig(
  enabled: true,
  settleDelay: Duration.zero,
  enableGlobalPointerCapture: false,
);

TugboatCollectorConfig _collector(String networkType) => TugboatCollectorConfig(
  baseUrl: 'http://127.0.0.1:9',
  apiKey: 'test',
  appInfo: const TugboatCollectorAppInfo(
    name: 'app',
    version: '1',
    buildNumber: '1',
    installationId: 'install',
    appId: 'app',
  ),
  deviceInfo: TugboatCollectorDeviceInfo(
    id: 'device',
    platform: 'android',
    screenSize: const TugboatCollectorScreenSize(width: 100, height: 100),
    screenDensity: 1,
    screenDpi: 160,
    screenPixelDensity: 1,
    networkType: networkType,
  ),
  ipInfo: const TugboatCollectorIpInfo(ip: '127.0.0.1'),
  locale: const TugboatCollectorLocaleInfo(language: 'en'),
);

/// Plays the platform side of `connectivity_plus`.
class _Platform {
  _Platform(this.tester, this.current) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_methods, (_) async => current);
    messenger.setMockStreamHandler(
      _updates,
      MockStreamHandler.inline(
        onListen: (_, events) {
          sink = events;
        },
        onCancel: (_) {
          sink = null;
        },
      ),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(_methods, null);
      messenger.setMockStreamHandler(_updates, null);
    });
  }

  final WidgetTester tester;
  List<String> current;
  MockStreamHandlerEventSink? sink;

  Future<void> change(List<String> types) async {
    current = types;
    sink?.success(types);
    await tester.pump();
  }
}

Future<void> _mount(WidgetTester tester, TugboatReplayConfig config) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) =>
          TugboatReplay.wrapApp(config: config, child: child!),
      home: const SizedBox.expand(),
    ),
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

List<Map<String, Object?>> _changes() => [
  for (final event in TugboatReplay.controller!.session!.events)
    if (event.type == 'connectivity_changed') event.data,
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

  testWidgets('records each change of type once, with the previous type', (
    tester,
  ) async {
    final platform = _Platform(tester, ['wifi']);
    await _mount(tester, _config);
    expect(_changes(), isEmpty);

    await platform.change(['wifi']);
    await platform.change(['wifi', 'vpn']);
    expect(_changes(), isEmpty, reason: 'still wifi');

    await platform.change(['none']);
    await platform.change(['mobile']);
    expect(_changes(), [
      {'previousNetworkType': 'wifi', 'networkType': 'none'},
      {'previousNetworkType': 'none', 'networkType': 'cellular'},
    ]);
    final event = TugboatReplay.controller!.session!.events.lastWhere(
      (event) => event.type == 'connectivity_changed',
    );
    expect(event.stream, TugboatEventStream.evidence);

    await _unmount(tester);
    expect(platform.sink, isNull, reason: 'stops listening on dispose');
  });

  testWidgets('records a change while the app is in the background', (
    tester,
  ) async {
    final platform = _Platform(tester, ['wifi']);
    await _mount(tester, _config);
    final controller = TugboatReplay.controller!;
    controller.recordAppLifecycleState(AppLifecycleState.paused);
    await platform.change(['mobile']);
    expect(_changes(), hasLength(1));
    await _unmount(tester);
  });

  testWidgets('records nothing after the session ends', (tester) async {
    final platform = _Platform(tester, ['wifi']);
    await _mount(tester, _config);
    await TugboatReplay.controller!.endSession();
    await platform.change(['mobile']);
    expect(_changes(), isEmpty);
    await _unmount(tester);
  });

  testWidgets('starts from the type session_start reported', (tester) async {
    _Platform(tester, ['mobile']);
    await _mount(tester, _config.copyWith(collector: _collector('wifi')));
    const change = {'previousNetworkType': 'wifi', 'networkType': 'cellular'};
    expect(_changes(), [change]);

    // A replaced session states the configured type again, so it needs the
    // correction too.
    TugboatReplay.controller!.clear();
    expect(_changes(), [change]);
    await _unmount(tester);
  });

  testWidgets('captureConnectivityChanges: false never asks the platform', (
    tester,
  ) async {
    final platform = _Platform(tester, ['wifi']);
    await _mount(tester, _config.copyWith(captureConnectivityChanges: false));
    expect(platform.sink, isNull);
    expect(_changes(), isEmpty);
    await _unmount(tester);
  });

  testWidgets('a missing plugin is not reported to the host', (tester) async {
    await _mount(tester, _config);
    expect(tester.takeException(), isNull);
    expect(_changes(), isEmpty);
    await _unmount(tester);
  });
}
