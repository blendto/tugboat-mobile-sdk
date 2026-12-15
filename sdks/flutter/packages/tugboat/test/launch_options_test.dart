import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/collector_config.dart';
import 'package:tugboat/src/launch_options.dart';
import 'package:tugboat/src/replay_config.dart';

TugboatCollectorConfig _collector({
  String baseUrl = 'https://collector.example.com',
}) {
  return TugboatCollectorConfig(
    baseUrl: baseUrl,
    apiKey: 'key',
    appInfo: const TugboatCollectorAppInfo(
      name: 'app',
      version: '1',
      buildNumber: '1',
      installationId: 'id',
      appId: 'com.example',
    ),
    deviceInfo: const TugboatCollectorDeviceInfo(
      id: 'device',
      platform: 'android',
      screenSize: TugboatCollectorScreenSize(width: 100, height: 200),
      screenDensity: 2,
      screenDpi: 320,
      screenPixelDensity: 2,
    ),
    ipInfo: const TugboatCollectorIpInfo(ip: '127.0.0.1'),
    locale: const TugboatCollectorLocaleInfo(),
  );
}

void main() {
  test('parseBool accepts 1/true/yes and bools', () {
    expect(TugboatLaunchParsers.parseBool(true), isTrue);
    expect(TugboatLaunchParsers.parseBool('1'), isTrue);
    expect(TugboatLaunchParsers.parseBool(' True '), isTrue);
    expect(TugboatLaunchParsers.parseBool('YES'), isTrue);
    expect(TugboatLaunchParsers.parseBool(null), isFalse);
    expect(TugboatLaunchParsers.parseBool('0'), isFalse);
    expect(TugboatLaunchParsers.parseBool('exploration'), isFalse);
  });

  test('fromMap trims and keeps raw collector URL for validation', () {
    final options = TugboatLaunchOptions.fromMap({
      'emitSceneInventory': '1',
      'acceptActionContext': true,
      'collectorBaseUrl': ' http://10.0.2.2:8787 ',
    });
    expect(options.emitSceneInventory, isTrue);
    expect(options.acceptActionContext, isTrue);
    expect(options.captureRequested, isTrue);
    expect(options.collectorBaseUrl, 'http://10.0.2.2:8787');
  });

  test('fromMap defaults to off', () {
    const options = TugboatLaunchOptions();
    expect(options.captureRequested, isFalse);
    expect(TugboatLaunchOptions.fromMap(const {}).captureRequested, isFalse);
  });

  test('fromMap trims the automation run id and drops blanks', () {
    expect(
      TugboatLaunchOptions.fromMap(const {
        'automationRunId': '  run-123  ',
      }).automationRunId,
      'run-123',
    );
    expect(
      TugboatLaunchOptions.fromMap(const {
        'automationRunId': '   ',
      }).automationRunId,
      isNull,
    );
    expect(const TugboatLaunchOptions().automationRunId, isNull);
  });

  test('toJson carries the automation run id only when set', () {
    expect(
      const TugboatLaunchOptions(
        automationRunId: 'run-123',
      ).toJson()['automationRunId'],
      'run-123',
    );
    expect(const TugboatLaunchOptions().toJson(), {
      'captureRequested': false,
      'emitSceneInventory': false,
      'acceptActionContext': false,
    });
  });

  test('parseLocalCollectorUrl allows only local http hosts', () {
    expect(
      TugboatLaunchParsers.parseLocalCollectorUrl('http://127.0.0.1:3000'),
      'http://127.0.0.1:3000',
    );
    expect(
      TugboatLaunchParsers.parseLocalCollectorUrl('http://LOCALHOST:8787'),
      'http://LOCALHOST:8787',
    );
    expect(
      TugboatLaunchParsers.parseLocalCollectorUrl('https://127.0.0.1:3000'),
      isNull,
    );
    expect(
      TugboatLaunchParsers.parseLocalCollectorUrl(
        'https://collector.example.com',
      ),
      isNull,
    );
    expect(
      TugboatLaunchParsers.parseLocalCollectorUrl(
        'http://127.0.0.1:3000/sdk?x=1',
      ),
      isNull,
    );
    expect(
      TugboatLaunchParsers.parseLocalCollectorUrl('http://user@127.0.0.1:3000'),
      isNull,
    );
  });

  test('resolve prefers runtime over build over fallback', () {
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: false,
        configuredBaseUrl: 'https://collector.example.com',
        runtimeBaseUrl: 'http://localhost:8787',
        buildBaseUrl: 'http://127.0.0.1:3000',
        localFallbackBaseUrl: 'http://10.0.2.2:3000',
      ),
      'http://localhost:8787',
    );
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: false,
        configuredBaseUrl: 'https://collector.example.com',
        buildBaseUrl: 'http://127.0.0.1:3000',
      ),
      'http://127.0.0.1:3000',
    );
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: false,
        configuredBaseUrl: 'https://collector.example.com',
      ),
      'https://collector.example.com',
    );
  });

  test('parseAutomationCollectorUrl allows local http and any https host', () {
    for (final url in [
      'http://127.0.0.1:3000',
      'http://10.0.2.2:3000',
      'https://quiet-river.trycloudflare.com',
      'https://quiet-river.trycloudflare.com/',
      'https://collector.example.com:8443',
      'https://127.0.0.1:3000',
      'https://[::1]:8443',
    ]) {
      expect(
        TugboatLaunchParsers.parseAutomationCollectorUrl(url),
        url,
        reason: url,
      );
    }
    expect(
      TugboatLaunchParsers.parseAutomationCollectorUrl('  https://a.example  '),
      'https://a.example',
    );
    for (final url in [
      null,
      '',
      '   ',
      'http://collector.example.com',
      'http://evil.example:8787',
      'https://',
      'https:///',
      'https://a.example/sdk',
      'https://a.example?x=1',
      'https://a.example#x',
      'https://user:pass@a.example',
      'ftp://a.example',
      'a.example',
      'https://a b.example',
      'https://a%20b.example',
      'https://.example',
      '://',
    ]) {
      expect(
        TugboatLaunchParsers.parseAutomationCollectorUrl(url),
        isNull,
        reason: '$url',
      );
    }
  });

  test('parseExplorationRunId keeps ids the collector accepts', () {
    expect(TugboatLaunchParsers.parseExplorationRunId(' run-1 '), 'run-1');
    expect(TugboatLaunchParsers.parseExplorationRunId(null), isNull);
    expect(TugboatLaunchParsers.parseExplorationRunId('  '), isNull);
    final longest = 'r' * TugboatLaunchParsers.maxExplorationRunIdLength;
    expect(TugboatLaunchParsers.parseExplorationRunId(longest), longest);
    expect(TugboatLaunchParsers.parseExplorationRunId('${longest}x'), isNull);
  });

  test('resolve accepts https runtime and build URLs outside release', () {
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: false,
        configuredBaseUrl: 'https://collector.example.com',
        runtimeBaseUrl: 'https://runtime.trycloudflare.com',
        buildBaseUrl: 'https://build.trycloudflare.com',
      ),
      'https://runtime.trycloudflare.com',
    );
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: false,
        configuredBaseUrl: 'https://collector.example.com',
        buildBaseUrl: 'https://build.trycloudflare.com',
        localFallbackBaseUrl: 'http://10.0.2.2:3000',
      ),
      'https://build.trycloudflare.com',
    );
  });

  test('resolve ignores http to non-local hosts and malformed URLs', () {
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: false,
        configuredBaseUrl: 'https://collector.example.com',
        runtimeBaseUrl: 'http://evil.example',
        buildBaseUrl: 'https://build.example/path',
      ),
      'https://collector.example.com',
    );
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: false,
        configuredBaseUrl: 'https://collector.example.com',
        runtimeBaseUrl: 'not a url',
        buildBaseUrl: 'http://build.example',
        localFallbackBaseUrl: 'http://10.0.2.2:3000',
      ),
      'http://10.0.2.2:3000',
    );
  });

  test('resolve ignores https runtime and build URLs in release', () {
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: true,
        configuredBaseUrl: 'https://collector.example.com',
        runtimeBaseUrl: 'https://runtime.trycloudflare.com',
        buildBaseUrl: 'https://build.trycloudflare.com',
      ),
      'https://collector.example.com',
    );
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: true,
        configuredBaseUrl: 'https://collector.example.com',
        buildBaseUrl: 'https://build.trycloudflare.com',
      ),
      'https://collector.example.com',
    );
  });

  test('resolve keeps the app\'s own URL in release, overrides ignored', () {
    expect(
      resolveTugboatCollectorBaseUrl(
        isRelease: true,
        configuredBaseUrl: 'https://collector.example.com',
        runtimeBaseUrl: 'http://localhost:8787',
        buildBaseUrl: 'http://127.0.0.1:3000',
        localFallbackBaseUrl: 'http://10.0.2.2:3000',
      ),
      'https://collector.example.com',
    );
  });

  test(
    'withDeviceFarmOverrides ORs capabilities without touching mask',
    () async {
      const config = TugboatReplayConfig(enabled: false, collector: null);
      final merged =
          await TugboatReplayConfig(
            enabled: false,
            screenshotMaskLevel: config.screenshotMaskLevel,
          ).withDeviceFarmOverrides(
            launchOptions: const TugboatLaunchOptions(emitSceneInventory: true),
            isRelease: true,
            logLaunch: false,
          );
      expect(merged.enabled, isTrue);
      expect(merged.emitSceneInventory, isTrue);
      expect(merged.acceptActionContext, isFalse);
      expect(
        merged.effectiveScreenshotMaskLevel,
        config.effectiveScreenshotMaskLevel,
      );
    },
  );

  test('withDeviceFarmOverrides is a no-op without launch input', () async {
    final config = TugboatReplayConfig(collector: _collector());
    final merged = await config.withDeviceFarmOverrides(
      launchOptions: const TugboatLaunchOptions(),
      isRelease: false,
      logLaunch: false,
    );
    expect(merged.enabled, isFalse);
    expect(merged.collector?.baseUrl, 'https://collector.example.com');
  });

  test('withDeviceFarmOverrides rewrites collector in debug only', () async {
    final debug = await TugboatReplayConfig(collector: _collector())
        .withDeviceFarmOverrides(
          launchOptions: const TugboatLaunchOptions(
            collectorBaseUrl: 'http://localhost:8787',
          ),
          isRelease: false,
          logLaunch: false,
        );
    expect(debug.collector?.baseUrl, 'http://localhost:8787');

    final release = await TugboatReplayConfig(collector: _collector())
        .withDeviceFarmOverrides(
          launchOptions: const TugboatLaunchOptions(
            collectorBaseUrl: 'http://localhost:8787',
          ),
          isRelease: true,
          logLaunch: false,
        );
    expect(release.collector?.baseUrl, 'https://collector.example.com');
  });

  test('withLaunchOptions takes an https launch URL in debug only', () {
    const launch = TugboatLaunchOptions(
      emitSceneInventory: true,
      collectorBaseUrl: 'https://quiet-river.trycloudflare.com',
      automationRunId: 'run-42',
    );
    final debug = TugboatReplayConfig(
      collector: _collector(),
    ).withLaunchOptions(launch, isRelease: false);
    expect(debug.collector?.baseUrl, 'https://quiet-river.trycloudflare.com');

    final release = TugboatReplayConfig(collector: _collector())
        .withLaunchOptions(
          launch,
          isRelease: true,
          buildCollectorBaseUrl: 'https://build.trycloudflare.com',
        );
    expect(release.collector?.baseUrl, 'https://collector.example.com');
  });

  test('withLaunchOptions names the run on the session outside release', () {
    const launch = TugboatLaunchOptions(automationRunId: ' run-42 ');
    expect(
      TugboatReplayConfig(
        collector: _collector(),
      ).withLaunchOptions(launch, isRelease: false).explorationRunId,
      'run-42',
    );
    expect(
      TugboatReplayConfig(
        collector: _collector(),
      ).withLaunchOptions(launch, isRelease: true).explorationRunId,
      isNull,
    );
    expect(
      TugboatReplayConfig(
        collector: _collector(),
        explorationRunId: 'host-run',
      ).withLaunchOptions(launch, isRelease: false).explorationRunId,
      'host-run',
      reason: "the host's own run id wins",
    );
    expect(
      TugboatReplayConfig(collector: _collector())
          .withLaunchOptions(
            TugboatLaunchOptions(automationRunId: 'r' * 257),
            isRelease: false,
          )
          .explorationRunId,
      isNull,
      reason: 'the collector rejects a batch with a longer id',
    );
  });

  test('fromPlatform decodes the native launch payload', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('tugboat/launch');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'getLaunchOptions');
          return <String, Object?>{
            'emitSceneInventory': '1',
            'acceptActionContext': true,
            'collectorBaseUrl': 'http://127.0.0.1:3000',
            'automationRunId': 'run-123',
          };
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final options = await TugboatLaunchOptions.fromPlatform();
    expect(options.emitSceneInventory, isTrue);
    expect(options.acceptActionContext, isTrue);
    expect(options.captureRequested, isTrue);
    expect(options.collectorBaseUrl, 'http://127.0.0.1:3000');
    expect(options.automationRunId, 'run-123');
  });

  test('fromPlatform falls back to off without a native plugin', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const options = TugboatLaunchOptions();
    expect(options.captureRequested, isFalse);
    final fromEmpty = TugboatLaunchOptions.fromMap(const {});
    expect(fromEmpty.captureRequested, isFalse);
  });

  test('fromMap decodes launch-argument-shaped raw strings', () {
    // iOS launch arguments arrive as raw strings (a bare flag yields
    // "true"); the environment-vs-argument precedence itself is resolved
    // natively before this map is built.
    final options = TugboatLaunchOptions.fromMap(const {
      'emitSceneInventory': 'true',
      'acceptActionContext': 'true',
      'collectorBaseUrl': 'http://127.0.0.1:8787',
      'automationRunId': 'run-9',
    });
    expect(options.emitSceneInventory, isTrue);
    expect(options.acceptActionContext, isTrue);
    expect(options.captureRequested, isTrue);
    expect(options.collectorBaseUrl, 'http://127.0.0.1:8787');
    expect(options.automationRunId, 'run-9');
    expect(options.toJson(), {
      'captureRequested': true,
      'emitSceneInventory': true,
      'acceptActionContext': true,
      'automationRunId': 'run-9',
    });
  });
}
