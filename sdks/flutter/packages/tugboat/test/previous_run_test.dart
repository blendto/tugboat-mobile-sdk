import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tugboat/src/collector_http_sink.dart';
import 'package:tugboat/src/previous_run.dart';
import 'package:tugboat/tugboat.dart';

final _t0 = DateTime.utc(2026, 12, 31, 10);

int _at(int seconds) => _t0.millisecondsSinceEpoch + seconds * 1000;

Map<String, Object?> _exit(
  int seconds, {
  int pid = 1,
  int reason = 6,
  int importance = 100,
  String? description,
  String? mainThread,
}) => {
  'timestampMs': _at(seconds),
  'pid': pid,
  'processName': 'com.example.app',
  'reason': reason,
  'importance': importance,
  'status': 0,
  'pssKb': 2048,
  'rssKb': 4096,
  'description': description,
  'mainThread': mainThread,
};

/// One device: its files, exit records and installed version.
class _Device {
  _Device() : directory = Directory.systemTemp.createTempSync('previous_run') {
    addTearDown(() => directory.deleteSync(recursive: true));
  }

  final Directory directory;
  List<Map<String, Object?>>? exits = [];
  TugboatInstalledVersion? version = (version: '1.0.0', buildNumber: '1');
  final List<int?> asked = [];

  File get file => File('${directory.path}/tugboat/previous_run.json');

  TugboatPreviousRun process(int pid) => TugboatPreviousRun(
    directory: () async => directory,
    readVersion: () async => version,
    readExits: (afterMs) async {
      asked.add(afterMs);
      return exits;
    },
    processId: pid,
  );
}

Future<List<TugboatPreviousRunEvent>> _start(
  TugboatPreviousRun process, {
  String session = 'session-a',
  int at = 0,
  bool exits = true,
  bool versionChanges = true,
}) => process.sessionStarted(
  sessionId: session,
  startedAt: _t0.add(Duration(seconds: at)),
  exits: exits,
  versionChanges: versionChanges,
);

void main() {
  group('exits', () {
    test(
      'are reported once, oldest first, with the session they ended',
      () async {
        final device = _Device();
        expect(await _start(device.process(1)), isEmpty);

        device.exits = [
          _exit(20, pid: 2, reason: 3, importance: 400),
          _exit(10, pid: 1),
        ];
        final events = await _start(device.process(3), session: 'b', at: 30);
        expect(
          [for (final event in events) event.type],
          ['app_exit', 'app_exit'],
        );
        expect(events.first.data, {
          'exitedAt': '2026-12-31T10:00:10.000Z',
          'reason': 'anr',
          'reasonCode': 6,
          'status': 0,
          'importance': 'foreground',
          'importanceCode': 100,
          'processName': 'com.example.app',
          'pssBytes': 2048 * 1024,
          'rssBytes': 4096 * 1024,
          'previousSessionId': 'session-a',
        });
        expect(events.last.data['reason'], 'low_memory');
        expect(events.last.data['importance'], 'cached');
        // Process 2 never had a session.
        expect(events.last.data, isNot(contains('previousSessionId')));

        expect(await _start(device.process(4), at: 40), isEmpty);
        expect(device.asked, [null, 0, _at(20)]);
      },
    );

    test('found on the first launch are only marked as seen', () async {
      final device = _Device()..exits = [_exit(-10)];
      expect(await _start(device.process(2)), isEmpty);
      expect(await _start(device.process(3)), isEmpty);
      device.exits!.add(_exit(5));
      expect(await _start(device.process(4)), hasLength(1));
    });

    test('are read only in the first session of a process', () async {
      final device = _Device();
      await _start(device.process(1));
      final process = device.process(2);
      await _start(process, session: 'b', at: 10);
      device.exits = [_exit(20, pid: 2)];
      expect(await _start(process, session: 'c', at: 15), isEmpty);
      final events = await _start(device.process(3), at: 30);
      expect(events.single.data['previousSessionId'], 'c');
    });

    test('name the id the collector gave the session', () async {
      final device = _Device();
      final process = device.process(1);
      await _start(process);
      await process.sessionRenamed('server-id');
      device.exits = [_exit(10)];
      final events = await _start(device.process(2), at: 20);
      expect(events.single.data['previousSessionId'], 'server-id');
    });

    test(
      'do not name a session that started later under the same pid',
      () async {
        final device = _Device();
        await _start(device.process(1), at: 10);
        device.exits = [_exit(5)];
        final events = await _start(device.process(2), at: 20);
        expect(events.single.data, isNot(contains('previousSessionId')));
      },
    );

    test('are not sent when the marker cannot be saved', () async {
      final device = _Device();
      await _start(device.process(1));
      device.exits = [_exit(10)];
      final blocker = Directory('${device.file.path}.tmp')..createSync();
      expect(await _start(device.process(2)), isEmpty);
      blocker.deleteSync();
      expect(await _start(device.process(3)), hasLength(1));
    });

    test('leave no marker where the platform keeps no records', () async {
      final device = _Device()..exits = null;
      await _start(device.process(1));
      final state = jsonDecode(device.file.readAsStringSync()) as Map;
      expect(state.keys, ['app']);
    });

    test('are not read when turned off', () async {
      final device = _Device();
      await _start(device.process(1), exits: false);
      expect(device.asked, isEmpty);
    });

    test('keep an unknown reason and importance as codes', () {
      final data = tugboatAppExitData(_exit(0, reason: 99, importance: 7));
      expect(data['reason'], 'unknown');
      expect(data['reasonCode'], 99);
      expect(data['importance'], 'unknown');
      expect(data['importanceCode'], 7);
    });

    test('drop memory the platform did not read', () {
      final data = tugboatAppExitData({..._exit(0), 'pssKb': 0, 'rssKb': 0});
      expect(
        data.keys,
        isNot(anyOf(contains('pssBytes'), contains('rssBytes'))),
      );
    });

    test('describe themselves without intent data, URLs or emails', () {
      expect(
        tugboatExitDescription(
          'Broadcast of Intent { act=a.b dat=app://x/y?token=1 cmp=c/.R } '
          'see https://e.com/p?q=1 for me@e.com',
        ),
        'Broadcast of Intent { act=a.b dat=<removed> cmp=c/.R } '
        'see <removed> for <removed>',
      );
      expect(tugboatExitDescription('x' * 1000), hasLength(256));
      expect(tugboatExitDescription(' '), isNull);
    });

    test('carry the main thread without scheduler details, capped', () {
      expect(
        tugboatMainThreadStack(
          '"main" prio=5 tid=1 Sleeping\n'
          '  | group="main" sCount=1\n'
          '  at java.lang.Thread.sleep(Native method)\n'
          '  - sleeping on <0x01> (a java.lang.Object)\n'
          '  native: #00 pc 01  /data/app/~~a1b2==/com.x-c3d4==/base.apk (f+8)\n'
          'DumpLatencyMs: 5.2\n',
        ),
        '"main" prio=5 tid=1 Sleeping\n'
        'at java.lang.Thread.sleep(Native method)\n'
        '- sleeping on <0x01> (a java.lang.Object)\n'
        'native: #00 pc 01  /data/app/base.apk (f+8)',
      );
      final short = tugboatMainThreadStack('at a.b\n' * 100)!;
      expect(short.split('\n'), hasLength(40));
      final long = tugboatMainThreadStack('at ${'x' * 500}\n' * 100)!;
      expect(long.length, lessThanOrEqualTo(4096));
      expect(tugboatMainThreadStack(null), isNull);
    });
  });

  group('version', () {
    test('change is reported once, either way', () async {
      final device = _Device();
      expect(await _start(device.process(1)), isEmpty);
      expect(await _start(device.process(2)), isEmpty);

      device.version = (version: '1.1.0', buildNumber: '2');
      final events = await _start(device.process(3));
      expect(events.single.type, 'app_version_changed');
      expect(events.single.data, {
        'previousVersion': '1.0.0',
        'previousBuildNumber': '1',
        'version': '1.1.0',
        'buildNumber': '2',
      });
      expect(await _start(device.process(4)), isEmpty);

      device.version = (version: '1.1.0', buildNumber: '1');
      final build = await _start(device.process(5));
      expect(build.single.data['previousBuildNumber'], '2');
    });

    test('is not read when turned off', () async {
      final device = _Device();
      await _start(device.process(1));
      device.version = (version: '2.0.0', buildNumber: '9');
      expect(await _start(device.process(2), versionChanges: false), isEmpty);
      expect(await _start(device.process(3)), hasLength(1));
    });

    test('starts over from a file that holds something else', () async {
      final device = _Device();
      device.file
        ..createSync(recursive: true)
        ..writeAsStringSync('not json');
      expect(await _start(device.process(1)), isEmpty);
      device.version = (version: '2.0.0', buildNumber: '9');
      expect(await _start(device.process(2)), hasLength(1));
    });
  });

  group('capture', () {
    tearDown(TugboatReplay.resetForTest);

    Future<_FakePreviousRun> mount(
      WidgetTester tester,
      TugboatReplayConfig config,
    ) async {
      final fake = _FakePreviousRun();
      TugboatPreviousRun.instance = fake;
      TugboatReplay.debugConfigureControllerForTest = (controller) {
        controller.debugExecuteCapture =
            ({required trigger, required force}) async =>
                controller.debugSeedFrame(trigger: trigger);
      };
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
      return fake;
    }

    const on = TugboatReplayConfig(
      enabled: true,
      settleDelay: Duration.zero,
      enableGlobalPointerCapture: false,
    );

    testWidgets('records the events in the session, on by default', (
      tester,
    ) async {
      final fake = await mount(tester, on);
      final session = TugboatReplay.controller!.session!;
      expect(fake.calls, ['${session.id} exits=true version=true']);
      final event = session.events.singleWhere((e) => e.type == 'app_exit');
      expect(event.data, {'reason': 'anr'});
      expect(event.stream, TugboatEventStream.evidence);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('does nothing with both options off', (tester) async {
      final fake = await mount(
        tester,
        on.copyWith(captureAppExits: false, captureAppVersionChanges: false),
      );
      expect(fake.calls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });
  });

  test('the collector sink reports the id the collector assigned', () async {
    final sink = CollectorHttpSink(
      config: const TugboatCollectorConfig(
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
      client: MockClient(
        (_) async => http.Response('{"sessionId":"server-id"}', 202),
      ),
    );
    final assigned = <String>[];
    sink.onSessionIdAssigned = assigned.add;
    sink.startSession(
      TugboatSession(
        id: 'local-id',
        startedAt: DateTime.now(),
        platform: 'android',
        viewport: const TugboatRect(0, 0, 100, 100),
      ),
    );
    await sink.flush();
    expect(assigned, ['server-id']);
    sink.dispose();
  });
}

class _FakePreviousRun extends TugboatPreviousRun {
  _FakePreviousRun()
    : super(
        directory: () async => Directory.systemTemp,
        readVersion: () async => null,
        readExits: (_) async => null,
      );

  final List<String> calls = [];

  @override
  Future<List<TugboatPreviousRunEvent>> sessionStarted({
    required String sessionId,
    required DateTime startedAt,
    required bool exits,
    required bool versionChanges,
  }) async {
    calls.add('$sessionId exits=$exits version=$versionChanges');
    return [
      (type: 'app_exit', data: const {'reason': 'anr'}),
    ];
  }
}
