import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/collector_mapper.dart';
import 'package:tugboat/src/device_state_capture.dart';
import 'package:tugboat/tugboat.dart';

const _battery = MethodChannel('dev.fluttercommunity.plus/battery');

const _config = TugboatReplayConfig(
  enabled: true,
  settleDelay: Duration.zero,
  enableGlobalPointerCapture: false,
);

const _types = {
  'thermal_state',
  'low_power_mode',
  'battery_sample',
  'storage_sample',
};

/// Plays the native side of the plugin and of `battery_plus`.
class _Device {
  _Device(this.tester) {
    messenger.setMockMethodCallHandler(DeviceStateCapture.channel, (
      call,
    ) async {
      calls.add(call.method);
      return switch (call.method) {
        'startDeviceState' || 'getDeviceState' => state,
        'getFreeStorageBytes' => freeBytes,
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(
      _battery,
      (call) async => switch (call.method) {
        'getBatteryLevel' => level ?? (throw PlatformException(code: 'none')),
        'getBatteryState' => charging,
        _ => null,
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(DeviceStateCapture.channel, null);
      messenger.setMockMethodCallHandler(_battery, null);
    });
  }

  final WidgetTester tester;
  final List<String> calls = [];
  Map<String, Object?> state = {'thermalState': 'none', 'lowPowerMode': false};
  int? level = 80;
  String charging = 'discharging';
  int? freeBytes = 123456789012;

  TestDefaultBinaryMessenger get messenger =>
      tester.binding.defaultBinaryMessenger;

  /// The platform reports a change.
  Future<void> change(Map<String, Object?> next) async {
    state = next;
    await messenger.handlePlatformMessage(
      DeviceStateCapture.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('deviceStateChanged', next),
      ),
      (_) {},
    );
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
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

Future<void> _lifecycle(WidgetTester tester, AppLifecycleState state) async {
  TugboatReplay.controller!.recordAppLifecycleState(state);
  await _settle(tester);
}

List<TugboatEvent> _events() => [
  for (final event in TugboatReplay.controller!.session!.events)
    if (_types.contains(event.type)) event,
];

List<Map<String, Object?>> _data(String type) => [
  for (final event in _events())
    if (event.type == type) event.data,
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

  testWidgets('records thermal state at session start and on each change', (
    tester,
  ) async {
    final device = _Device(tester);
    await _mount(tester, _config);
    await device.change({'thermalState': 'none', 'lowPowerMode': false});
    await device.change({'thermalState': 'light', 'lowPowerMode': false});
    await device.change({'thermalState': 'moderate', 'lowPowerMode': false});
    await device.change({'thermalState': 'new_level', 'lowPowerMode': false});
    expect(_data('thermal_state'), [
      {'trigger': 'session_start', 'level': 'nominal', 'platformLevel': 'none'},
      {'trigger': 'changed', 'level': 'fair', 'platformLevel': 'light'},
      {'trigger': 'changed', 'level': 'fair', 'platformLevel': 'moderate'},
      {'trigger': 'changed', 'level': 'unknown', 'platformLevel': 'new_level'},
    ]);
    expect(_data('low_power_mode'), hasLength(1));
    await _unmount(tester);
  });

  for (final MapEntry(key: platform, value: level) in {
    'none': 'nominal',
    'light': 'fair',
    'moderate': 'fair',
    'severe': 'serious',
    'critical': 'critical',
    'emergency': 'critical',
    'shutdown': 'critical',
    'nominal': 'nominal',
    'fair': 'fair',
    'serious': 'serious',
    'unknown': 'unknown',
  }.entries) {
    testWidgets('normalises $platform to $level', (tester) async {
      _Device(tester).state = {'thermalState': platform};
      await _mount(tester, _config);
      expect(_data('thermal_state').single['level'], level);
      await _unmount(tester);
    });
  }

  testWidgets('records low-power mode at session start and on each change', (
    tester,
  ) async {
    final device = _Device(tester);
    await _mount(tester, _config);
    await device.change({'thermalState': 'none', 'lowPowerMode': true});
    await device.change({'thermalState': 'none', 'lowPowerMode': false});
    expect(_data('low_power_mode'), [
      {'trigger': 'session_start', 'enabled': false},
      {'trigger': 'changed', 'enabled': true},
      {'trigger': 'changed', 'enabled': false},
    ]);
    await _unmount(tester);
  });

  testWidgets('picks up a change missed while the app was suspended', (
    tester,
  ) async {
    final device = _Device(tester);
    await _mount(tester, _config);
    await _lifecycle(tester, AppLifecycleState.paused);
    device.state = {'thermalState': 'severe', 'lowPowerMode': true};
    await _lifecycle(tester, AppLifecycleState.resumed);
    expect(_data('thermal_state').last, {
      'trigger': 'changed',
      'level': 'serious',
      'platformLevel': 'severe',
    });
    expect(_data('low_power_mode').last, {
      'trigger': 'changed',
      'enabled': true,
    });
    await _unmount(tester);
  });

  testWidgets('samples battery and storage on lifecycle changes', (
    tester,
  ) async {
    final device = _Device(tester);
    await _mount(tester, _config);
    device.level = 79;
    // Flutter sends both on the way out.
    await _lifecycle(tester, AppLifecycleState.hidden);
    await _lifecycle(tester, AppLifecycleState.paused);
    device
      ..level = 81
      ..charging = 'connected_not_charging'
      ..freeBytes = 5;
    await _lifecycle(tester, AppLifecycleState.resumed);
    expect(_data('battery_sample'), [
      {
        'trigger': 'session_start',
        'batteryPercent': 80,
        'chargingState': 'discharging',
      },
      {
        'trigger': 'app_backgrounded',
        'batteryPercent': 79,
        'chargingState': 'discharging',
      },
      {
        'trigger': 'app_foregrounded',
        'batteryPercent': 81,
        'chargingState': 'connected_not_charging',
      },
    ]);
    expect(_data('storage_sample'), [
      {'trigger': 'app_backgrounded', 'freeBytes': 123456789012},
      {'trigger': 'app_foregrounded', 'freeBytes': 5},
    ]);
    await _unmount(tester);
  });

  testWidgets('samples battery on the memory interval only when that is on', (
    tester,
  ) async {
    _Device(tester);
    await _mount(
      tester,
      _config.copyWith(
        captureMemorySamples: true,
        memorySampleInterval: const Duration(seconds: 10),
      ),
    );
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 10));
    await _settle(tester);
    expect(_data('battery_sample').map((data) => data['trigger']), [
      'session_start',
      'interval',
      'interval',
    ]);
    await _unmount(tester);

    await _mount(tester, _config);
    await tester.pump(const Duration(minutes: 5));
    await _settle(tester);
    expect(_data('battery_sample'), hasLength(1));
    await _unmount(tester);
  });

  testWidgets('leaves out what the platform cannot read', (tester) async {
    final device = _Device(tester)
      ..state = {'thermalState': null, 'lowPowerMode': true}
      ..level = null
      ..freeBytes = null;
    await _mount(tester, _config);
    device.charging = 'unknown';
    await _lifecycle(tester, AppLifecycleState.paused);
    expect(_events(), hasLength(2));
    expect(_data('low_power_mode'), [
      {'trigger': 'session_start', 'enabled': true},
    ]);
    expect(_data('battery_sample'), [
      {'trigger': 'session_start', 'chargingState': 'discharging'},
    ]);
    await _unmount(tester);
  });

  testWidgets('records nothing on a host without the plugins', (tester) async {
    await _mount(tester, _config);
    await _lifecycle(tester, AppLifecycleState.paused);
    await _lifecycle(tester, AppLifecycleState.resumed);
    expect(_events(), isEmpty);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('every capture can be turned off', (tester) async {
    final device = _Device(tester);
    await _mount(
      tester,
      _config.copyWith(
        captureThermalState: false,
        captureLowPowerMode: false,
        captureBatterySamples: false,
        captureStorageSamples: false,
      ),
    );
    await _lifecycle(tester, AppLifecycleState.paused);
    await _lifecycle(tester, AppLifecycleState.resumed);
    await device.change({'thermalState': 'severe', 'lowPowerMode': true});
    expect(_events(), isEmpty);
    expect(device.calls.where((call) => call != 'getProcessStart'), isEmpty);
    await _unmount(tester);
  });

  testWidgets('a replaced session states its own starting point', (
    tester,
  ) async {
    final device = _Device(tester);
    await _mount(tester, _config);
    TugboatReplay.controller!.clear();
    await _settle(tester);
    expect(_events().map((event) => (event.type, event.data['trigger'])), [
      ('thermal_state', 'session_start'),
      ('low_power_mode', 'session_start'),
      ('battery_sample', 'session_start'),
    ]);
    expect(device.calls, isNot(contains('stopDeviceState')));
    await _unmount(tester);
    expect(device.calls.last, 'stopDeviceState');
  });

  testWidgets('stops when the session ends', (tester) async {
    final device = _Device(tester);
    await _mount(tester, _config);
    final before = _events().length;
    await TugboatReplay.controller!.endSession();
    expect(device.calls.last, 'stopDeviceState');
    await device.change({'thermalState': 'severe', 'lowPowerMode': true});
    await _lifecycle(tester, AppLifecycleState.paused);
    expect(_events(), hasLength(before));
    await _unmount(tester);
  });

  testWidgets('goes to the collector as generic evidence', (tester) async {
    _Device(tester);
    await _mount(tester, _config);
    final event = _events().first;
    final wire = mapTugboatEventToCollectorEvent(
      event: event,
      sessionStartedAt: DateTime.utc(2026),
      collectorConfig: const TugboatCollectorConfig(
        baseUrl: 'http://127.0.0.1:9',
        apiKey: 'test',
        appInfo: TugboatCollectorAppInfo(
          name: 'app',
          version: '1',
          buildNumber: '1',
          installationId: 'install',
          appId: 'app',
        ),
        deviceInfo: TugboatCollectorDeviceInfo(
          id: 'device',
          platform: 'android',
          screenSize: TugboatCollectorScreenSize(width: 100, height: 100),
          screenDensity: 1,
          screenDpi: 160,
          screenPixelDensity: 1,
        ),
        ipInfo: TugboatCollectorIpInfo(ip: '127.0.0.1'),
        locale: TugboatCollectorLocaleInfo(language: 'en'),
      ),
    );
    expect(wire['eventType'], 'thermal_state');
    expect(wire['stream'], 'evidence');
    expect(wire['enrichmentCandidate'], isFalse);
    expect(wire['payload'], {
      'trigger': 'session_start',
      'level': 'nominal',
      'platformLevel': 'none',
    });
    await _unmount(tester);
  });
}
