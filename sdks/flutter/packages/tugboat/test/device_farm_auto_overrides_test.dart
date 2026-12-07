import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/collector_config.dart';
import 'package:tugboat/src/controller.dart';
import 'package:tugboat/src/launch_options.dart';
import 'package:tugboat/src/replay_config.dart';
import 'package:tugboat/src/tugboat.dart';

TugboatCollectorConfig _collector() {
  return const TugboatCollectorConfig(
    baseUrl: 'https://prod.example',
    apiKey: 'key',
    appInfo: TugboatCollectorAppInfo(
      name: 'app',
      version: '1',
      buildNumber: '1',
      installationId: 'id',
      appId: 'com.example',
    ),
    deviceInfo: TugboatCollectorDeviceInfo(
      id: 'device',
      platform: 'android',
      screenSize: TugboatCollectorScreenSize(width: 100, height: 200),
      screenDensity: 2,
      screenDpi: 320,
      screenPixelDensity: 2,
    ),
    ipInfo: TugboatCollectorIpInfo(ip: '127.0.0.1'),
    locale: TugboatCollectorLocaleInfo(),
  );
}

/// The config the mounted capture runs with, after [launch] is read.
Future<TugboatReplayConfig?> _mountedConfig(
  WidgetTester tester,
  TugboatLaunchOptions launch,
  TugboatReplayConfig config,
) async {
  TugboatReplayController? mounted;
  TugboatReplay.debugLaunchOptionsOverride = launch;
  TugboatReplay.debugConfigureControllerForTest = (controller) =>
      mounted = controller;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) =>
          TugboatReplay.wrapApp(config: config, child: child!),
      home: const Text('home'),
    ),
  );
  await tester.pump();
  return mounted?.config;
}

void main() {
  setUp(TugboatReplay.resetForTest);
  tearDown(TugboatReplay.resetForTest);

  testWidgets("a walk's launch inputs apply without the host merging them", (
    tester,
  ) async {
    final config = await _mountedConfig(
      tester,
      const TugboatLaunchOptions(
        emitSceneInventory: true,
        acceptActionContext: true,
        collectorBaseUrl: 'http://127.0.0.1:8787',
      ),
      TugboatReplayConfig(collector: _collector()),
    );
    expect(config, isNotNull, reason: 'the launch request starts capture');
    expect(config!.collector?.baseUrl, 'http://127.0.0.1:8787');
    expect(config.emitSceneInventory, isTrue);
    expect(config.acceptActionContext, isTrue);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('without launch inputs the host config is used as is', (
    tester,
  ) async {
    final config = await _mountedConfig(
      tester,
      const TugboatLaunchOptions(),
      TugboatReplayConfig(enabled: true, collector: _collector()),
    );
    expect(config!.collector?.baseUrl, 'https://prod.example');
    expect(config.emitSceneInventory, isFalse);
  });

  testWidgets('a non-local collector URL from the launch is ignored', (
    tester,
  ) async {
    final config = await _mountedConfig(
      tester,
      const TugboatLaunchOptions(
        emitSceneInventory: true,
        collectorBaseUrl: 'https://elsewhere.example',
      ),
      TugboatReplayConfig(collector: _collector()),
    );
    expect(config!.collector?.baseUrl, 'https://prod.example');
  });
}
