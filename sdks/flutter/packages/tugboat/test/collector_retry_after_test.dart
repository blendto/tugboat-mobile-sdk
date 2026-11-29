import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tugboat/src/collector_config.dart';
import 'package:tugboat/src/collector_http_sink.dart';
import 'package:tugboat/src/models.dart';
import 'package:tugboat/src/retry_after.dart';

import 'helpers/conformance_fixture.dart';

/// A stopwatch the test advances by hand, standing in for the monotonic clock.
class _FakeStopwatch implements Stopwatch {
  Duration time = Duration.zero;

  @override
  int get frequency => 1000000;
  @override
  Duration get elapsed => time;
  @override
  int get elapsedMicroseconds => time.inMicroseconds;
  @override
  int get elapsedMilliseconds => time.inMilliseconds;
  @override
  int get elapsedTicks => time.inMicroseconds;
  @override
  bool get isRunning => true;
  @override
  void reset() => time = Duration.zero;
  @override
  void start() {}
  @override
  void stop() {}
}

TugboatCollectorConfig _config({
  Duration maxRetryAfter = const Duration(seconds: 60),
  Duration maxEndingRetryAfter = const Duration(seconds: 10),
  Duration eventFlushInterval = const Duration(hours: 1),
}) => TugboatCollectorConfig(
  baseUrl: 'http://collector.test',
  apiKey: 'pmk_test',
  eventFlushInterval: eventFlushInterval,
  maxRetryAfter: maxRetryAfter,
  maxEndingRetryAfter: maxEndingRetryAfter,
  appInfo: const TugboatCollectorAppInfo(
    name: 'Example App',
    version: '1.0.0',
    buildNumber: '1',
    installationId: 'inst_1',
    appId: 'com.example.app',
  ),
  deviceInfo: const TugboatCollectorDeviceInfo(
    id: 'device_client',
    platform: 'ios',
    screenSize: TugboatCollectorScreenSize(width: 390, height: 844),
    screenDensity: 3,
    screenDpi: 460,
    screenPixelDensity: 3,
  ),
  ipInfo: const TugboatCollectorIpInfo(ip: '127.0.0.1'),
  locale: const TugboatCollectorLocaleInfo(language: 'en'),
);

TugboatSession _session() => TugboatSession(
  id: 'session-local',
  startedAt: DateTime.utc(2026, 6, 19),
  platform: 'ios',
  viewport: const TugboatRect(0, 0, 390, 844),
);

TugboatEvent _event(int i) => TugboatEvent(
  id: 'event-$i',
  atMs: i,
  type: 'capture_diagnostic',
  data: {'index': i},
);

void _frame(CollectorHttpSink sink, int no) => sink.recordFrame(
  TugboatFrame(
    id: 'frame-$no',
    atMs: no,
    width: 1,
    height: 1,
    contentHash: 'hash-$no',
  ),
  Uint8List(1),
  sessionId: 'session-local',
);

typedef _Answer = (int, Map<String, String>);

/// A collector whose answers the test scripts per path.
class _Collector {
  _Collector({
    Duration maxRetryAfter = const Duration(seconds: 60),
    Duration maxEndingRetryAfter = const Duration(seconds: 10),
    DateTime? wall,
    // The timer path runs on the real clock with caps of a few hundred
    // milliseconds: `fake_async` is not a direct dev dependency.
    bool realClock = false,
    Duration eventFlushInterval = const Duration(hours: 1),
  }) {
    sink = CollectorHttpSink(
      config: _config(
        maxRetryAfter: maxRetryAfter,
        maxEndingRetryAfter: maxEndingRetryAfter,
        eventFlushInterval: eventFlushInterval,
      ),
      stopwatchFactory: realClock ? null : () => watch,
      wallClock: () => wall ?? DateTime.utc(2026, 6, 19),
      identityDebounceDuration: const Duration(hours: 1),
      client: MockClient((request) async {
        final path = request.url.path;
        posts.add(
          path == '/v1/sessions'
              ? '$path:${(jsonDecode(request.body) as Map)['eventType']}'
              : path,
        );
        final answer = answers[path]?.call() ?? (202, const <String, String>{});
        final body = path == '/v1/sessions'
            ? jsonEncode({'sessionId': 'sess_server'})
            : '{}';
        return http.Response(body, answer.$1, headers: answer.$2);
      }),
    );
  }

  final watch = _FakeStopwatch();
  final posts = <String>[];
  final answers = <String, _Answer Function()>{};
  late final CollectorHttpSink sink;

  int count(String post) => posts.where((p) => p == post).length;

  Future<void> start() async {
    sink.startSession(_session());
    await sink.flush();
    posts.clear();
  }

  void advance(Duration d) => watch.time += d;
}

void main() {
  group('parseRetryAfter', () {
    final file = File('${findConformanceRoot().path}/retry_after_vectors.json');
    final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final cap = Duration(milliseconds: json['capMs'] as int);
    final now = DateTime.fromMicrosecondsSinceEpoch(
      json['nowWallUs'] as int,
      isUtc: true,
    );
    for (final v in json['vectors'] as List) {
      final vector = v as Map<String, dynamic>;
      final raw = vector['raw'] as String;
      final expected = vector['expectedMs'] as int?;
      test('${jsonEncode(raw)} -> $expected', () {
        final got = parseRetryAfter(raw, nowWall: now, cap: cap);
        expect(got?.inMilliseconds, expected);
      });
    }
  });

  group('events lane', () {
    test(
      'holds on 429 with delta-seconds, then sends once it passes',
      () async {
        final c = _Collector();
        await c.start();
        c.answers['/v1/events/batch'] = () => (429, {'retry-after': '5'});
        c.sink.recordEvent(_event(0));
        await c.sink.flush();
        expect(c.count('/v1/events/batch'), 1);

        c.answers.remove('/v1/events/batch');
        c.sink.recordEvent(_event(1));
        await c.sink.flush();
        c.advance(const Duration(seconds: 4));
        await c.sink.flush();
        expect(c.count('/v1/events/batch'), 1, reason: 'still waiting');

        c.advance(const Duration(seconds: 1));
        await c.sink.flush();
        expect(c.count('/v1/events/batch'), greaterThan(1));
        c.sink.dispose();
      },
    );

    test('503 with an HTTP date waits until that date', () async {
      final c = _Collector(wall: DateTime.utc(2026, 6, 19));
      await c.start();
      c.answers['/v1/events/batch'] = () =>
          (503, {'retry-after': 'Fri, 19 Jun 2026 00:00:10 GMT'});
      c.sink.recordEvent(_event(0));
      await c.sink.flush();
      c.answers.remove('/v1/events/batch');
      c.advance(const Duration(seconds: 9));
      await c.sink.flush();
      expect(c.count('/v1/events/batch'), 1);
      c.advance(const Duration(seconds: 1));
      await c.sink.flush();
      expect(c.count('/v1/events/batch'), greaterThan(1));
      c.sink.dispose();
    });

    test('the wait is capped by config', () async {
      final c = _Collector(maxRetryAfter: const Duration(seconds: 7));
      await c.start();
      c.answers['/v1/events/batch'] = () => (429, {'retry-after': '3600'});
      c.sink.recordEvent(_event(0));
      await c.sink.flush();
      c.answers.remove('/v1/events/batch');
      c.advance(const Duration(seconds: 6));
      await c.sink.flush();
      expect(c.count('/v1/events/batch'), 1);
      c.advance(const Duration(seconds: 1));
      await c.sink.flush();
      expect(c.count('/v1/events/batch'), greaterThan(1));
      c.sink.dispose();
    });

    test(
      'fresh events stay pending, not parked, while the lane waits',
      () async {
        final c = _Collector();
        await c.start();
        c.answers['/v1/events/batch'] = () => (429, {'retry-after': '5'});
        for (var i = 0; i < 15; i++) {
          c.sink.recordEvent(_event(i));
        }
        await c.sink.flush();
        // One batch of 10 was sent; the rest were not sent behind it.
        expect(c.count('/v1/events/batch'), 1);
        c.answers.remove('/v1/events/batch');
        c.advance(const Duration(seconds: 5));
        await c.sink.flush();
        expect(c.sink.droppedCount, 0);
        expect(c.count('/v1/events/batch'), 3);
        c.sink.dispose();
      },
    );

    test('other statuses and bad values keep flush-trigger pacing', () async {
      for (final (status, header) in [
        (500, '5'),
        (429, null),
        (429, 'soon'),
        (503, '0'),
        (202, '5'),
      ]) {
        final c = _Collector();
        await c.start();
        c.answers['/v1/events/batch'] = () =>
            (status, {if (header != null) 'retry-after': header});
        c.sink.recordEvent(_event(0));
        await c.sink.flush();
        await c.sink.flush();
        // A retry status without a usable wait is retried on the next flush.
        expect(
          c.count('/v1/events/batch'),
          status == 202 ? 1 : greaterThan(1),
          reason: '$status / $header',
        );
        c.sink.dispose();
      }
    });
  });

  group('lanes are independent', () {
    test('frames still upload while the events lane waits', () async {
      final c = _Collector();
      await c.start();
      c.answers['/v1/events/batch'] = () => (429, {'retry-after': '30'});
      c.sink.recordEvent(_event(0));
      await c.sink.flush();
      _frame(c.sink, 1);
      await c.sink.flush();
      expect(c.count('/v1/frames'), 1);
      c.sink.dispose();
    });

    test('a waiting frames lane does not hold events', () async {
      final c = _Collector();
      await c.start();
      c.answers['/v1/frames'] = () => (503, {'retry-after': '30'});
      _frame(c.sink, 1);
      await c.sink.flush();
      final frames = c.count('/v1/frames');
      c.sink.recordEvent(_event(0));
      _frame(c.sink, 2);
      await c.sink.flush();
      expect(c.count('/v1/frames'), frames, reason: 'frames lane waits');
      expect(c.count('/v1/events/batch'), greaterThan(0));
      c.sink.dispose();
    });

    test('the lifecycle lane waits alone', () async {
      final c = _Collector();
      c.answers['/v1/sessions'] = () => (503, {'retry-after': '20'});
      c.sink.startSession(_session());
      await c.sink.flush();
      expect(c.count('/v1/sessions:session_start'), 1);
      await c.sink.flush();
      expect(c.count('/v1/sessions:session_start'), 1);
      c.answers.remove('/v1/sessions');
      c.advance(const Duration(seconds: 20));
      await c.sink.flush();
      expect(c.count('/v1/sessions:session_start'), 2);
      c.sink.dispose();
    });
  });

  group('ending session', () {
    test('lifecycle waits take the shorter cap', () async {
      final c = _Collector();
      await c.start();
      c.answers['/v1/sessions'] = () => (429, {'retry-after': '120'});
      await c.sink.endSession();
      expect(c.count('/v1/sessions:session_end'), 1);
      c.answers.remove('/v1/sessions');
      c.advance(const Duration(seconds: 9));
      await c.sink.flush();
      expect(c.count('/v1/sessions:session_end'), 1);
      c.advance(const Duration(seconds: 1));
      await c.sink.flush();
      expect(c.count('/v1/sessions:session_end'), 2);
      c.sink.dispose();
    });

    test('a longer running lifecycle wait shrinks to the ending cap', () async {
      final c = _Collector();
      c.answers['/v1/sessions'] = () => (503, {'retry-after': '60'});
      c.sink.startSession(_session());
      await c.sink.flush();
      c.answers.remove('/v1/sessions');
      await c.sink.endSession();
      expect(c.count('/v1/sessions:session_start'), 1);
      c.advance(const Duration(seconds: 10));
      await c.sink.flush();
      expect(c.count('/v1/sessions:session_start'), 2);
      c.sink.dispose();
    });
  });

  group('timer path (real clock, millisecond caps)', () {
    const tick = Duration(milliseconds: 500);

    test('session_end is resent at the ending cap', () async {
      final c = _Collector(
        maxEndingRetryAfter: const Duration(milliseconds: 150),
        realClock: true,
      );
      await c.start();
      c.answers['/v1/sessions'] = () => (429, {'retry-after': '120'});
      await c.sink.endSession();
      expect(c.count('/v1/sessions:session_end'), 1);
      c.answers.remove('/v1/sessions');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(c.count('/v1/sessions:session_end'), 1);
      await Future<void>.delayed(tick);
      expect(c.count('/v1/sessions:session_end'), 2);
      c.sink.dispose();
    });

    test(
      'held session_start, then events, then session_end, in order',
      () async {
        final c = _Collector(
          maxEndingRetryAfter: const Duration(milliseconds: 200),
          realClock: true,
        );
        c.answers['/v1/sessions'] = () => (429, {'retry-after': '60'});
        c.sink.startSession(_session());
        await c.sink.flush();
        c.answers.remove('/v1/sessions');
        c.sink.recordEvent(_event(0));
        await c.sink.endSession();
        expect(c.posts, ['/v1/sessions:session_start']);
        await Future<void>.delayed(tick);
        expect(c.posts, [
          '/v1/sessions:session_start',
          '/v1/sessions:session_start',
          '/v1/events/batch',
          '/v1/sessions:session_end',
        ]);
        c.sink.dispose();
      },
    );

    test('the events lane stays quiet until its wait ends', () async {
      final c = _Collector(
        maxRetryAfter: const Duration(milliseconds: 300),
        eventFlushInterval: const Duration(milliseconds: 40),
        realClock: true,
      );
      await c.start();
      c.answers['/v1/events/batch'] = () => (429, {'retry-after': '3600'});
      c.sink.recordEvent(_event(0));
      await c.sink.flush();
      expect(c.count('/v1/events/batch'), 1);
      c.answers.remove('/v1/events/batch');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.count('/v1/events/batch'), 1);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // The resend, plus the upload diagnostic the 429 queued.
      expect(c.count('/v1/events/batch'), greaterThanOrEqualTo(2));
      c.sink.dispose();
    });
  });

  group('dispose with a waiting lifecycle lane', () {
    test(
      'session_end gets one immediate attempt that ignores the wait',
      () async {
        final c = _Collector();
        await c.start();
        c.answers['/v1/sessions'] = () => (429, {'retry-after': '120'});
        await c.sink.endSession();
        expect(c.count('/v1/sessions:session_end'), 1);
        c.answers.remove('/v1/sessions');
        c.sink.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(c.count('/v1/sessions:session_end'), 2);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(c.count('/v1/sessions:session_end'), 2);
      },
    );

    test('queued events on a waiting lane are dropped at dispose', () async {
      final c = _Collector();
      await c.start();
      c.answers['/v1/events/batch'] = () => (429, {'retry-after': '60'});
      c.sink.recordEvent(_event(0));
      await c.sink.flush();
      c.answers.remove('/v1/events/batch');
      c.sink.recordEvent(_event(1));
      c.sink.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.count('/v1/events/batch'), 1);
      expect(c.count('/v1/sessions:session_end'), 0);
    });

    test('no waiting lane and no queued session_end: nothing extra', () async {
      final c = _Collector();
      await c.start();
      c.sink.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.posts, isEmpty);
    });

    test('the ending cap never exceeds maxRetryAfter', () async {
      final c = _Collector(
        maxRetryAfter: const Duration(seconds: 3),
        maxEndingRetryAfter: const Duration(seconds: 30),
      );
      await c.start();
      c.answers['/v1/sessions'] = () => (429, {'retry-after': '120'});
      await c.sink.endSession();
      c.answers.remove('/v1/sessions');
      c.advance(const Duration(seconds: 3));
      await c.sink.flush();
      expect(c.count('/v1/sessions:session_end'), 2);
      c.sink.dispose();
    });
  });
}
