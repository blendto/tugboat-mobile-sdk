import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tugboat/tugboat.dart';
import 'package:tugboat_http/tugboat_http.dart';

class _Transport extends http.BaseClient {
  _Transport(this.handle);

  final Future<http.StreamedResponse> Function(http.BaseRequest) handle;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handle(request);

  @override
  void close() => closed = true;
}

void main() {
  final url = Uri.parse('https://example.test/users/secret?token=private');
  tearDown(TugboatReplay.resetForTest);

  test('dormant client skips route resolution and forwards close', () async {
    var resolutions = 0;
    final inner = _Transport(
      (_) async => http.StreamedResponse(const Stream.empty(), 204),
    );
    final client = TugboatHttpClient(
      inner,
      routeResolver: (_) {
        resolutions++;
        return '/users/:id';
      },
    );
    expect((await client.get(url)).statusCode, 204);
    expect(resolutions, 0);
    client.close();
    expect(inner.closed, isTrue);
  });

  testWidgets('observes headers and send failures without consuming streams', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TugboatReplay.wrapApp(
          config: const TugboatReplayConfig(enabled: true),
          child: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pump();
    try {
      final request = http.Request('POST', url);
      final body = StreamController<List<int>>();
      final response = http.StreamedResponse(body.stream, 503);
      final inner = _Transport((actual) async {
        expect(actual, same(request));
        return response;
      });
      final client = TugboatHttpClient(
        inner,
        routeResolver: (_) => '/users/:id',
      );
      expect(await client.send(request), same(response));
      expect(body.hasListener, isFalse);
      final events = TugboatReplay.controller!.session!.events.where(
        (event) => event.type == 'network_call',
      );
      final data = events.single.data;
      expect(data['method'], 'POST');
      expect(data['statusCode'], 503);
      expect(data['route'], '/users/:id');
      expect(data['outcome'], 'response');
      expect(data.containsKey('errorResponseBody'), isFalse);
      expect(data.toString(), isNot(contains('secret')));
      expect(data.toString(), isNot(contains('private')));
      final drain = response.stream.drain<void>();
      await body.close();
      await drain;

      for (final (error, outcome) in [
        (http.ClientException('private'), 'network_error'),
        (http.RequestAbortedException(url), 'cancelled'),
      ]) {
        final failing = TugboatHttpClient(
          _Transport((_) async => throw error),
          routeResolver: (_) => '/users/:id',
        );
        await expectLater(failing.get(url), throwsA(same(error)));
        expect(events.last.data['outcome'], outcome);
        expect(events.last.data.toString(), isNot(contains('private')));
      }
      for (final resolver in <String? Function(Uri)>[
        (_) => null,
        (_) => '/bad?query',
        (_) => throw StateError('resolver failed'),
      ]) {
        expect(
          await TugboatHttpClient(inner, routeResolver: resolver).send(request),
          same(response),
        );
      }
      expect(events, hasLength(3));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      TugboatReplay.resetForTest();
      await tester.pump(const Duration(seconds: 10));
    }
  });

  testWidgets('a pending request is unfinished until its headers arrive', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TugboatReplay.wrapApp(
          config: const TugboatReplayConfig(enabled: true),
          child: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pump();
    try {
      final controller = TugboatReplay.controller!;
      List<TugboatEvent> events(String type) => controller.session!.events
          .where((event) => event.type == type)
          .toList();
      final pending = Completer<http.StreamedResponse>();
      // Two adapters in one stack still list the call once.
      final client = TugboatHttpClient(
        TugboatHttpClient(
          _Transport((_) => pending.future),
          routeResolver: (_) => '/inner',
        ),
        routeResolver: (_) => '/users/:id',
      );
      final response = client.send(http.Request('GET', url));

      controller.recordAppLifecycleState(AppLifecycleState.paused);
      final data = events('unfinished_requests').single.data;
      expect(data['reason'], 'app_backgrounded');
      expect(data['inFlightCount'], 1);
      final request = (data['requests']! as List).single as Map;
      expect(request['method'], 'GET');
      expect(request['route'], '/users/:id');
      expect(data.toString(), isNot(contains('secret')));
      expect(data.toString(), isNot(contains('private')));

      pending.complete(http.StreamedResponse(const Stream.empty(), 204));
      await response;
      expect(events('network_call').single.data['route'], '/users/:id');
      controller.recordAppLifecycleState(AppLifecycleState.resumed);
      controller.recordAppLifecycleState(AppLifecycleState.paused);
      expect(events('unfinished_requests'), hasLength(1));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      TugboatReplay.resetForTest();
      await tester.pump(const Duration(seconds: 10));
    }
  });

  testWidgets('a client wrapped in another records each call once', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TugboatReplay.wrapApp(
          config: const TugboatReplayConfig(enabled: true),
          child: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pump();
    try {
      final events = TugboatReplay.controller!.session!.events.where(
        (event) => event.type == 'network_call',
      );
      final tokenUrl = Uri.parse('https://example.test/token');
      late final TugboatHttpClient tokenClient;
      var innerResolutions = 0;
      final transport = _Transport((request) async {
        if (request.url.path == '/users/secret') {
          // A different request made while the marked send runs is its own call.
          await tokenClient.get(tokenUrl);
        }
        return http.StreamedResponse(const Stream.empty(), 200);
      });
      tokenClient = TugboatHttpClient(
        transport,
        routeResolver: (_) => '/token',
      );
      final inner = TugboatHttpClient(
        transport,
        routeResolver: (_) {
          innerResolutions++;
          return '/inner';
        },
      );
      final outer = TugboatHttpClient(inner, routeResolver: (_) => '/outer');

      expect((await outer.get(url)).statusCode, 200);

      expect(events.map((e) => e.data['route']), ['/token', '/outer']);
      expect(innerResolutions, 0);

      // Alone, the inner client is the outermost and records.
      await inner.get(Uri.parse('https://example.test/alone'));
      expect(events.last.data['route'], '/inner');
      expect(events, hasLength(3));

      // The mark ends with the call.
      await outer.get(Uri.parse('https://example.test/again'));
      expect(events, hasLength(4));
      expect(events.last.data['route'], '/outer');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      TugboatReplay.resetForTest();
      await tester.pump(const Duration(seconds: 10));
    }
  });

  for (final enabled in [true, false]) {
    testWidgets('body sizes with captureNetworkBytes: $enabled', (
      tester,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TugboatReplay.wrapApp(
            config: TugboatReplayConfig(
              enabled: true,
              captureNetworkBytes: enabled,
            ),
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      try {
        Future<Map<String, Object?>> sizesOf(
          http.BaseRequest request, {
          int? contentLength,
        }) async {
          await TugboatHttpClient(
            _Transport(
              (_) async => http.StreamedResponse(
                const Stream.empty(),
                200,
                contentLength: contentLength,
              ),
            ),
            routeResolver: (_) => '/r',
          ).send(request);
          final data = TugboatReplay.controller!.session!.events
              .lastWhere((event) => event.type == 'network_call')
              .data;
          return {
            for (final entry in data.entries)
              if (entry.key.contains('Bytes')) entry.key: entry.value,
          };
        }

        expect(
          await sizesOf(
            http.Request('POST', url)..body = 'é',
            contentLength: 9,
          ),
          enabled
              ? {
                  'requestBytes': 2,
                  'requestBytesSource': 'content_length',
                  'responseBytes': 9,
                  'responseBytesSource': 'content_length',
                }
              : isEmpty,
        );
        // Unknown on both sides: nothing is read to find out.
        expect(await sizesOf(http.StreamedRequest('POST', url)), isEmpty);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        TugboatReplay.resetForTest();
        await tester.pump(const Duration(seconds: 10));
      }
    });
  }
}
