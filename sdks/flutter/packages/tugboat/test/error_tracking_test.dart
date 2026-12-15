// BLE-652: `TugboatReplay.captureException`, the uncaught-error hooks and the
// fatal error kept on disk. The payload rules are pinned by
// conformance/evidence/error/ (conformance_fixtures_test.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tugboat/src/collector_http_sink.dart';
import 'package:tugboat/src/error_event.dart';
import 'package:tugboat/src/error_tracking.dart';
import 'package:tugboat/tugboat.dart';

const _baseConfig = TugboatReplayConfig(
  enabled: true,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  enableGlobalPointerCapture: false,
  capturePixelRatio: 1.0,
);

TugboatCollectorConfig _collectorConfig(String baseUrl) =>
    TugboatCollectorConfig(
      baseUrl: baseUrl,
      apiKey: 'pmk_test',
      eventFlushInterval: const Duration(hours: 1),
      appInfo: const TugboatCollectorAppInfo(
        name: 'Example App',
        version: '1.0.0',
        buildNumber: '1',
        installationId: 'inst_1',
        appId: 'com.example.app',
      ),
      deviceInfo: const TugboatCollectorDeviceInfo(
        id: 'device_client',
        platform: 'android',
        screenSize: TugboatCollectorScreenSize(width: 390, height: 844),
        screenDensity: 3,
        screenDpi: 460,
        screenPixelDensity: 3,
      ),
      ipInfo: const TugboatCollectorIpInfo(ip: '127.0.0.1'),
      locale: const TugboatCollectorLocaleInfo(language: 'en'),
    );

Future<void> _pumpCapture(
  WidgetTester tester,
  TugboatReplayConfig config,
) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) =>
          TugboatReplay.wrapApp(config: config, child: child!),
      home: const SizedBox.expand(),
    ),
  );
  await tester.pump();
  await tester.pump();
}

List<TugboatEvent> _errorEvents() => [
  for (final event in TugboatReplay.controller!.session!.events)
    if (event.type == 'error') event,
];

/// Saves the process-wide handlers and puts them back, so a test can install
/// Sentry- and Crashlytics-style fakes and Tugboat's hooks freely.
class _Handlers {
  _Handlers()
    : flutter = FlutterError.onError,
      platform = PlatformDispatcher.instance.onError;

  final FlutterExceptionHandler? flutter;
  final ErrorCallback? platform;

  void restore() {
    TugboatErrorHooks.debugUninstall();
    FlutterError.onError = flutter;
    PlatformDispatcher.instance.onError = platform;
  }
}

/// What a Crashlytics-style setup installs: it replaces both handlers, and
/// its platform handler returns true (the error is handled).
List<String> _installCrashlyticsStyle() {
  final calls = <String>[];
  FlutterError.onError = (details) =>
      calls.add('crashlytics.flutter:${details.exception}');
  PlatformDispatcher.instance.onError = (error, stack) {
    calls.add('crashlytics.platform:$error');
    return true;
  };
  return calls;
}

/// What a Sentry-style setup installs: it wraps the handlers already set and
/// returns what the previous platform handler returns.
List<String> _installSentryStyle({List<String>? into}) {
  final calls = into ?? <String>[];
  final previousFlutter = FlutterError.onError;
  final previousPlatform = PlatformDispatcher.instance.onError;
  FlutterError.onError = (details) {
    calls.add('sentry.flutter:${details.exception}');
    previousFlutter?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    calls.add('sentry.platform:$error');
    return previousPlatform?.call(error, stack) ?? false;
  };
  return calls;
}

FlutterErrorDetails _details(Object error, {bool silent = false}) =>
    FlutterErrorDetails(
      exception: error,
      stack: StackTrace.fromString(
        '#0      main (package:app/main.dart:1:1)\n',
      ),
      silent: silent,
    );

bool _platformError(Object error) => PlatformDispatcher.instance.onError!(
  error,
  StackTrace.fromString('#0      run (package:app/run.dart:2:2)\n'),
);

void main() {
  group('hooks', () {
    late _Handlers saved;
    late List<String> calls;

    void installTugboat() => TugboatErrorHooks.install(
      onCaught: (error, stack, mechanism) =>
          calls.add('tugboat.$mechanism:$error'),
      afterChain: () => calls.add('tugboat.afterChain'),
    );

    setUp(() {
      saved = _Handlers();
      calls = [];
    });
    tearDown(() => saved.restore());

    test('chain to Crashlytics-style handlers and keep their result', () {
      final crashlytics = _installCrashlyticsStyle();
      installTugboat();

      FlutterError.reportError(_details(StateError('a')));
      expect(_platformError(ArgumentError('b')), isTrue);

      expect(calls, [
        'tugboat.flutter_error:Bad state: a',
        'tugboat.afterChain',
        'tugboat.platform_dispatcher:Invalid argument(s): b',
        'tugboat.afterChain',
      ]);
      expect(crashlytics, [
        'crashlytics.flutter:Bad state: a',
        'crashlytics.platform:Invalid argument(s): b',
      ]);
    });

    test('chain to Sentry wrapping Crashlytics, both still fire', () {
      final others = _installCrashlyticsStyle();
      _installSentryStyle(into: others);
      installTugboat();

      FlutterError.reportError(_details(StateError('a')));
      expect(_platformError('boom'), isTrue);

      expect(others, [
        'sentry.flutter:Bad state: a',
        'crashlytics.flutter:Bad state: a',
        'sentry.platform:boom',
        'crashlytics.platform:boom',
      ]);
      expect(calls.where((c) => !c.endsWith('afterChain')), [
        'tugboat.flutter_error:Bad state: a',
        'tugboat.platform_dispatcher:boom',
      ]);
    });

    test('Sentry installed after Tugboat still reaches Crashlytics once', () {
      final others = _installCrashlyticsStyle();
      installTugboat();
      _installSentryStyle(into: others);
      installTugboat(); // a second mount: no second chain

      FlutterError.reportError(_details(StateError('a')));
      expect(_platformError('boom'), isTrue);

      expect(others, [
        'sentry.flutter:Bad state: a',
        'crashlytics.flutter:Bad state: a',
        'sentry.platform:boom',
        'crashlytics.platform:boom',
      ]);
      expect(
        calls.where((c) => c.startsWith('tugboat.flutter_error')),
        hasLength(1),
      );
      expect(
        calls.where((c) => c.startsWith('tugboat.platform')),
        hasLength(1),
      );
    });

    test('a second install does not double-chain', () {
      final crashlytics = _installCrashlyticsStyle();
      installTugboat();
      installTugboat();

      FlutterError.reportError(_details(StateError('a')));
      _platformError('boom');

      expect(crashlytics, hasLength(2));
      expect(calls.where((c) => !c.endsWith('afterChain')), hasLength(2));
    });

    test('platform result is the previous handler\'s, false without one', () {
      PlatformDispatcher.instance.onError = (error, stack) => false;
      installTugboat();
      expect(_platformError('x'), isFalse);

      saved.restore();
      PlatformDispatcher.instance.onError = null;
      installTugboat();
      expect(_platformError('y'), isFalse);
    });

    test('silent Flutter errors are passed on but not recorded', () {
      final crashlytics = _installCrashlyticsStyle();
      installTugboat();

      FlutterError.reportError(_details(StateError('quiet'), silent: true));

      expect(crashlytics, ['crashlytics.flutter:Bad state: quiet']);
      expect(calls, ['tugboat.afterChain']);
    });

    test('a throwing previous handler still throws, after cleanup', () {
      FlutterError.onError = (details) => throw StateError('handler');
      installTugboat();

      expect(
        () => FlutterError.reportError(_details('x')),
        throwsA(isA<StateError>()),
      );
      expect(calls, ['tugboat.flutter_error:x', 'tugboat.afterChain']);
    });

    test('a throwing recorder never stops the previous handler', () {
      final crashlytics = _installCrashlyticsStyle();
      TugboatErrorHooks.install(
        onCaught: (error, stack, mechanism) => throw StateError('recorder'),
        afterChain: () => throw StateError('cleanup'),
      );

      FlutterError.reportError(_details('x'));
      expect(_platformError('y'), isTrue);
      expect(crashlytics, ['crashlytics.flutter:x', 'crashlytics.platform:y']);
    });
  });

  group('exception chain', () {
    test('type, message and the given stack', () {
      final chain = tugboatExceptionChain(
        StateError('no element'),
        StackTrace.fromString('#0 a\n'),
        mechanism: 'manual',
        handled: true,
      );
      expect(chain, hasLength(1));
      expect(chain.single.type, 'StateError');
      expect(chain.single.value, 'Bad state: no element');
      expect(chain.single.rawStack, '#0 a\n');
      expect(chain.single.mechanism.type, 'manual');
      expect(chain.single.mechanism.handled, isTrue);
    });

    test('unwraps AsyncError and takes its stack', () {
      final chain = tugboatExceptionChain(
        AsyncError(FormatException('bad'), StackTrace.fromString('#0 b\n')),
        null,
        mechanism: 'platform_dispatcher',
        handled: false,
      );
      expect(chain.single.type, 'FormatException');
      expect(chain.single.rawStack, '#0 b\n');
    });

    test('a thrown Error brings its own stack', () {
      late Object caught;
      try {
        throw ArgumentError('x');
      } catch (e) {
        caught = e;
      }
      final chain = tugboatExceptionChain(
        caught,
        null,
        mechanism: 'manual',
        handled: true,
      );
      expect(chain.single.rawStack, contains('error_tracking_test.dart'));
    });

    test('a message is bounded before the recorder sees it', () {
      final chain = tugboatExceptionChain(
        'x' * 5000,
        null,
        mechanism: 'manual',
        handled: true,
      );
      expect(chain.single.value!.length, TugboatErrorLimits.maxValueLength + 1);
    });

    test('a throwing toString leaves the message out', () {
      final chain = tugboatExceptionChain(
        _BadToString(),
        null,
        mechanism: 'manual',
        handled: true,
      );
      expect(chain.single.type, '_BadToString');
      expect(chain.single.value, isNull);
    });
  });

  group('captureException', () {
    tearDown(TugboatReplay.resetForTest);

    testWidgets('records a handled manual error with screen and properties', (
      tester,
    ) async {
      await _pumpCapture(
        tester,
        _baseConfig.copyWith(errorTracking: const TugboatErrorTracking()),
      );
      TugboatReplay.controller!.debugSetCurrentRoute('/checkout');

      TugboatReplay.captureException(
        StateError('no element'),
        stackTrace: StackTrace.fromString(
          '#0      pay (package:shop/pay.dart:9:3)\n',
        ),
        properties: {'orderId': 'o-123'},
      );

      final event = _errorEvents().single;
      expect(event.stream, TugboatEventStream.evidence);
      expect(event.data, {
        'level': 'error',
        'exceptions': [
          {
            'type': 'StateError',
            'value': 'Bad state: no element',
            'mechanism': {'type': 'manual', 'handled': true},
            'stacktrace': {
              'type': 'raw',
              'raw': '#0      pay (package:shop/pay.dart:9:3)\n',
            },
          },
        ],
        'screen': '/checkout',
        'properties': {'orderId': 'o-123'},
        'capture': {
          'messages': 'keep',
          'truncated': false,
          'droppedExceptions': 0,
          'droppedProperties': 0,
        },
      });
    });

    testWidgets('without a stack, uses the stack of the call', (tester) async {
      await _pumpCapture(
        tester,
        _baseConfig.copyWith(errorTracking: const TugboatErrorTracking()),
      );
      TugboatReplay.captureException('plain');
      final exception =
          (_errorEvents().single.data['exceptions'] as List).single as Map;
      expect(exception['type'], 'String');
      expect(
        (exception['stacktrace'] as Map)['raw'],
        contains('error_tracking_test.dart'),
      );
    });

    testWidgets('records nothing while error tracking is not configured', (
      tester,
    ) async {
      await _pumpCapture(tester, _baseConfig);
      TugboatReplay.captureException(StateError('x'));
      expect(_errorEvents(), isEmpty);
      expect(TugboatErrorHooks.installed, isFalse);
    });

    testWidgets('messages: drop sends no message', (tester) async {
      await _pumpCapture(
        tester,
        _baseConfig.copyWith(
          errorTracking: const TugboatErrorTracking(
            messages: TugboatErrorMessagePolicy.drop,
          ),
        ),
      );
      TugboatReplay.captureException(StateError('secret user data'));
      final data = _errorEvents().single.data;
      final exception = (data['exceptions'] as List).single as Map;
      expect(exception.containsKey('value'), isFalse);
      expect(exception['type'], 'StateError');
      expect((data['capture'] as Map)['messages'], 'drop');
    });

    testWidgets('buildId overrides the default build id; blank keeps it', (
      tester,
    ) async {
      // Tests run on the JIT, where the default (the AOT snapshot id) is absent.
      expect(tugboatErrorBuildId(), isNull);
      await _pumpCapture(
        tester,
        _baseConfig.copyWith(
          errorTracking: const TugboatErrorTracking(buildId: 'symbols-42'),
        ),
      );
      TugboatReplay.captureException(StateError('x'));
      expect(_errorEvents().single.data['buildId'], 'symbols-42');
      expect(
        tugboatErrorBuildIdFor(const TugboatErrorTracking(buildId: '  ')),
        isNull,
      );
      expect(
        const TugboatErrorTracking(buildId: 'a'),
        isNot(const TugboatErrorTracking(buildId: 'b')),
      );
    });

    testWidgets('never throws: no session, bad properties', (tester) async {
      expect(
        () => TugboatReplay.captureException(StateError('x')),
        returnsNormally,
      );
      await _pumpCapture(
        tester,
        _baseConfig.copyWith(errorTracking: const TugboatErrorTracking()),
      );
      expect(
        () => TugboatReplay.captureException(
          _BadToString(),
          properties: {
            'object': Object(),
            'nested': {
              'deep': [Object()],
            },
          },
        ),
        returnsNormally,
      );
      expect(_errorEvents(), hasLength(1));
    });
  });

  group('autocapture', () {
    tearDown(TugboatReplay.resetForTest);

    testWidgets('records uncaught errors and still calls Crashlytics', (
      tester,
    ) async {
      final saved = _Handlers();
      final crashlytics = _installCrashlyticsStyle();
      await _pumpCapture(
        tester,
        _baseConfig.copyWith(
          errorTracking: const TugboatErrorTracking(autocapture: true),
        ),
      );
      TugboatReplay.controller!.debugSetCurrentRoute('/cart');

      FlutterError.reportError(_details(StateError('layout')));
      final platformResult = _platformError(const FormatException('json'));
      saved.restore();

      expect(platformResult, isTrue);
      expect(crashlytics, [
        'crashlytics.flutter:Bad state: layout',
        'crashlytics.platform:FormatException: json',
      ]);
      final events = _errorEvents();
      expect(events, hasLength(2));
      expect(events[0].data['level'], 'error');
      expect(events[0].data['screen'], '/cart');
      expect(
        ((events[0].data['exceptions'] as List).single as Map)['mechanism'],
        {'type': 'flutter_error', 'handled': false},
      );
      expect(
        ((events[1].data['exceptions'] as List).single as Map)['mechanism'],
        {'type': 'platform_dispatcher', 'handled': false},
      );
    });

    testWidgets('a remount does not install the hooks twice', (tester) async {
      final saved = _Handlers();
      final crashlytics = _installCrashlyticsStyle();
      final config = _baseConfig.copyWith(
        errorTracking: const TugboatErrorTracking(autocapture: true),
      );
      await _pumpCapture(tester, config);
      TugboatReplay.deactivate();
      await tester.pump();
      await tester.pump();
      TugboatReplay.activate(activationRequestId: 'again');
      await tester.pump();
      await tester.pump();
      await tester.pump();

      FlutterError.reportError(_details(StateError('once')));
      saved.restore();

      expect(crashlytics, ['crashlytics.flutter:Bad state: once']);
      expect(_errorEvents(), hasLength(1));
    });

    testWidgets('autocapture off installs no hook', (tester) async {
      final before = FlutterError.onError;
      await _pumpCapture(
        tester,
        _baseConfig.copyWith(errorTracking: const TugboatErrorTracking()),
      );
      expect(TugboatErrorHooks.installed, isFalse);
      expect(FlutterError.onError, same(before));
    });
  });

  group('fatal errors', () {
    late Directory dir;
    late TugboatPendingFatalStore previousStore;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('tugboat_fatal_');
      previousStore = TugboatPendingFatalStore.instance;
    });
    tearDown(() {
      TugboatPendingFatalStore.instance = previousStore;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    TugboatPendingFatalStore store() =>
        TugboatPendingFatalStore(directory: () async => dir);

    File pendingFile() =>
        File('${dir.path}/tugboat/${TugboatPendingFatalStore.pendingFileName}');

    test(
      'store: written synchronously, read back by the next launch',
      () async {
        final thisLaunch = store();
        final event = {'eventType': 'error', 'sessionId': 's-1', 'payload': {}};
        expect(thisLaunch.writeSync(event), isFalse, reason: 'not prepared');
        await thisLaunch.prepare();
        expect(thisLaunch.writeSync(event), isTrue);
        expect(pendingFile().existsSync(), isTrue);

        // The handler returned: nothing is left for the next launch.
        thisLaunch.clearSync();
        expect(await store().takeUnsent(), isEmpty);

        // The process died before the handler returned.
        expect(thisLaunch.writeSync(event), isTrue);
        final nextLaunch = store();
        expect(await nextLaunch.takeUnsent(), [event]);
        expect(pendingFile().existsSync(), isFalse, reason: 'moved aside');
        expect(await nextLaunch.takeUnsent(), [
          event,
        ], reason: 'until answered');
        await nextLaunch.deleteUnsent();
        expect(await store().takeUnsent(), isEmpty);
      },
    );

    test('store: a corrupt file is dropped', () async {
      await Directory('${dir.path}/tugboat').create(recursive: true);
      pendingFile().writeAsStringSync('{not json');
      expect(await store().takeUnsent(), isEmpty);
      pendingFile().writeAsStringSync(jsonEncode({'eventType': 'tap'}));
      expect(await store().takeUnsent(), isEmpty);
    });

    testWidgets(
      'a hooked error is on disk as fatal while the previous handler runs, '
      'and gone after it returns',
      (tester) async {
        final saved = _Handlers();
        addTearDown(TugboatReplay.resetForTest);
        final fatalStore = TugboatPendingFatalStore.instance = store();
        await tester.runAsync(fatalStore.prepare);
        await _pumpCapture(
          tester,
          _baseConfig.copyWith(
            collector: _collectorConfig('http://127.0.0.1:9'),
            errorTracking: const TugboatErrorTracking(autocapture: true),
          ),
        );
        final controller = TugboatReplay.controller!;
        controller.debugSetCurrentRoute('/checkout');

        Map<String, Object?>? onDiskDuringHandler;
        FlutterError.onError = (details) {
          // A handler that would end the process sees the error on disk.
          onDiskDuringHandler =
              jsonDecode(pendingFile().readAsStringSync())
                  as Map<String, Object?>;
        };
        TugboatErrorHooks.debugUninstall();
        TugboatReplay.debugInstallErrorHooksForTest();
        try {
          FlutterError.reportError(_details(StateError('dying')));
        } finally {
          saved.restore();
        }

        final fatal = onDiskDuringHandler!;
        expect(fatal['eventType'], 'error');
        expect(fatal['stream'], 'evidence');
        // session_start is not answered here: the local id it started under.
        expect(fatal['sessionId'], controller.session!.id);
        expect(fatal['atMs'], isA<int>());
        expect(fatal['triggeredAt'], isA<String>());
        final payload = fatal['payload'] as Map<String, Object?>;
        expect(payload['level'], 'fatal');
        expect(payload['screen'], '/checkout');
        expect((payload['exceptions'] as List).single, {
          'type': 'StateError',
          'value': 'Bad state: dying',
          'mechanism': {'type': 'flutter_error', 'handled': false},
          'stacktrace': {
            'type': 'raw',
            'raw': '#0      main (package:app/main.dart:1:1)\n',
          },
        });
        expect(pendingFile().existsSync(), isFalse);
        expect(_errorEvents().single.data['level'], 'error');
      },
    );

    Map<String, Object?> deadLaunchEvent() => {
      'id': 'event-dead',
      'atMs': 4200,
      'triggeredAt': '2026-12-15T10:00:04.200Z',
      'sessionId': 'collector-session-dead',
      'eventType': 'error',
      'stream': 'evidence',
      'payload': {
        'level': 'fatal',
        'exceptions': [
          {
            'type': 'StateError',
            'mechanism': {'type': 'flutter_error', 'handled': false},
          },
        ],
        'properties': {},
        'capture': {
          'messages': 'keep',
          'truncated': false,
          'droppedExceptions': 0,
          'droppedProperties': 0,
        },
      },
    };

    testWidgets('the next launch hands it to the collector sink', (
      tester,
    ) async {
      addTearDown(TugboatReplay.resetForTest);
      final fatal = deadLaunchEvent();
      final lastLaunch = store();
      await tester.runAsync(() async {
        await lastLaunch.prepare();
        lastLaunch.writeSync(fatal); // never cleared: the process died
      });
      TugboatPendingFatalStore.instance = store();

      await _pumpCapture(
        tester,
        _baseConfig.copyWith(
          collector: _collectorConfig('http://127.0.0.1:9'),
          errorTracking: const TugboatErrorTracking(),
        ),
      );
      final sink = TugboatReplay.controller!.debugCollectorHttpSink!;
      await _waitFor(tester, () => sink.debugPreviousLaunchEvents.isNotEmpty);

      expect(sink.debugPreviousLaunchEvents, [fatal]);
      expect(pendingFile().existsSync(), isFalse);
      expect(
        File(
          '${dir.path}/tugboat/${TugboatPendingFatalStore.unsentFileName}',
        ).existsSync(),
        isTrue,
        reason: 'kept until the collector answers',
      );
    });

    testWidgets('without error tracking the file is left for later', (
      tester,
    ) async {
      addTearDown(TugboatReplay.resetForTest);
      final lastLaunch = store();
      await tester.runAsync(() async {
        await lastLaunch.prepare();
        lastLaunch.writeSync(deadLaunchEvent());
      });
      TugboatPendingFatalStore.instance = store();

      await _pumpCapture(
        tester,
        _baseConfig.copyWith(collector: _collectorConfig('http://127.0.0.1:9')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      final sink = TugboatReplay.controller!.debugCollectorHttpSink!;
      expect(sink.debugPreviousLaunchEvents, isEmpty);
      expect(pendingFile().existsSync(), isTrue);
    });
  });

  group('collector sink, previous launch events', () {
    final config = _collectorConfig('http://collector.test');
    final session = TugboatSession(
      id: 'local-session',
      startedAt: DateTime.utc(2026, 12, 15, 10),
      platform: 'android',
      viewport: const TugboatRect(0, 0, 390, 844),
    );

    ({CollectorHttpSink sink, List<List<Object?>> batches}) sinkWith(
      int Function() batchStatus,
    ) {
      final batches = <List<Object?>>[];
      final client = MockClient((request) async {
        if (request.url.path == '/v1/sessions') {
          return http.Response(
            jsonEncode({'accepted': true, 'sessionId': 'collector-now'}),
            202,
          );
        }
        final body = jsonDecode(request.body) as Map<String, Object?>;
        batches.add(body['events'] as List<Object?>);
        return http.Response('{}', batchStatus());
      });
      return (
        sink: CollectorHttpSink(config: config, client: client),
        batches: batches,
      );
    }

    final stored = <String, Object?>{
      'id': 'event-old',
      'sessionId': 'collector-old',
      'eventType': 'error',
      'payload': {'level': 'fatal'},
    };

    test('sent in its own batch, untouched, then settled', () async {
      final (:sink, :batches) = sinkWith(() => 202);
      var settled = 0;
      sink.startSession(session);
      sink.addPreviousLaunchEvents([
        Map.of(stored),
      ], onSettled: () async => settled++);
      await sink.flush();
      await sink.flush();

      expect(batches, [
        [stored],
      ]);
      expect(settled, 1);
      expect(sink.debugPreviousLaunchEvents, isEmpty);
      sink.dispose();
    });

    test('kept while the collector asks for a retry, dropped on 4xx', () async {
      var status = 503;
      final (:sink, :batches) = sinkWith(() => status);
      var settled = 0;
      sink.startSession(session);
      sink.addPreviousLaunchEvents([
        Map.of(stored),
      ], onSettled: () async => settled++);
      await sink.flush();
      expect(settled, 0);
      expect(sink.debugPreviousLaunchEvents, hasLength(1));

      status = 400;
      await sink.flush();
      expect(settled, 1);
      expect(sink.debugPreviousLaunchEvents, isEmpty);
      expect(batches.length, greaterThanOrEqualTo(2));
      expect(batches.every((b) => b.length == 1), isTrue);
      sink.dispose();
    });

    test('persistence copy carries the session id it would be sent with', () {
      final (:sink, batches: _) = sinkWith(() => 202);
      sink.startSession(session);
      final mapped = sink.collectorEventForPersistence(
        TugboatEvent(
          id: 'event-1',
          atMs: 1500,
          type: 'error',
          stream: TugboatEventStream.evidence,
          data: const {'level': 'fatal'},
        ),
      )!;
      // Before session_start is answered: the local id it started under.
      expect(mapped['sessionId'], 'local-session');
      expect(mapped['eventType'], 'error');
      expect(mapped['atMs'], 1500);
      expect(mapped['triggeredAt'], '2026-12-15T10:00:01.500Z');
      expect(mapped['payload'], {'level': 'fatal'});
      sink.dispose();
    });
  });
}

class _BadToString {
  @override
  String toString() => throw StateError('no');
}

Future<void> _waitFor(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'timed out');
}
