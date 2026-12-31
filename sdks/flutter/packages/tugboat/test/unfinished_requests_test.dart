import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/unfinished_requests.dart';
import 'package:tugboat/tugboat.dart';

const _config = TugboatReplayConfig(
  enabled: true,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  enableGlobalPointerCapture: false,
  capturePixelRatio: 1,
);

List<TugboatEvent> _events(TugboatSession session, String type) =>
    session.events.where((event) => event.type == type).toList();

List<Map<String, Object?>> _unfinished([TugboatSession? session]) => [
  for (final event in _events(
    session ?? TugboatReplay.controller!.session!,
    'unfinished_requests',
  ))
    event.data,
];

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

NavigatorState _navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  setUp(() {
    TugboatReplay.debugConfigureControllerForTest = (controller) {
      controller.debugExecuteCapture =
          ({required trigger, required force}) async =>
              controller.debugSeedFrame(trigger: trigger);
    };
  });
  tearDown(TugboatReplay.resetForTest);

  group('tracker', () {
    test('caps the list by count, oldest first, and counts them all', () {
      final tracker = TugboatUnfinishedRequests();
      // Held, as an adapter holds the token of a call in flight.
      final held = [
        for (var i = 0; i < 25; i++)
          tracker.start(method: 'GET', route: '/r/$i', startedAtMs: i * 10),
      ];
      held.first.finish();

      final data = tracker.snapshot(
        reason: TugboatUnfinishedRequestsReason.sessionEnd,
        nowMs: 1000,
      )!;

      expect(data['inFlightCount'], 24);
      final requests = data['requests']! as List;
      expect(requests, hasLength(TugboatUnfinishedRequests.maxListed));
      expect(requests.first, {
        'method': 'GET',
        'route': '/r/1',
        'inFlightMs': 990,
      });
      expect(data.containsKey('screen'), isFalse);
      expect(held, hasLength(25));
    });

    test('caps the list by size', () {
      final tracker = TugboatUnfinishedRequests();
      final held = [
        for (var i = 0; i < 10; i++)
          tracker.start(
            method: 'GET',
            route: '/r',
            startedAtMs: 0,
            startedOnScreen: 'é' * 1000,
          ),
      ];
      final data = tracker.snapshot(
        reason: TugboatUnfinishedRequestsReason.sessionEnd,
        nowMs: 0,
      )!;
      expect(data['inFlightCount'], 10);
      expect(data['requests'], hasLength(3));
      expect(held, hasLength(10));
    });

    test('forgets finished calls first, then the oldest', () {
      final tracker = TugboatUnfinishedRequests();
      final held = [
        for (var i = 0; i < TugboatUnfinishedRequests.maxTracked; i++)
          tracker.start(method: 'GET', route: '/r/$i', startedAtMs: 0),
      ];
      held[5].finish();
      Map<String, Object?> snapshot() => tracker.snapshot(
        reason: TugboatUnfinishedRequestsReason.sessionEnd,
        nowMs: 0,
      )!;
      Object? first() =>
          ((snapshot()['requests']! as List).first as Map)['route'];

      held.add(tracker.start(method: 'GET', route: '/x', startedAtMs: 0));
      expect(snapshot()['inFlightCount'], TugboatUnfinishedRequests.maxTracked);
      expect(first(), '/r/0');

      held.add(tracker.start(method: 'GET', route: '/y', startedAtMs: 0));
      expect(snapshot()['inFlightCount'], TugboatUnfinishedRequests.maxTracked);
      expect(first(), '/r/1');
    });
  });

  testWidgets('a route change lists what is in flight, then it finishes', (
    tester,
  ) async {
    var now = 0;
    await _pumpApp(tester);
    final controller = TugboatReplay.controller!;
    controller.debugElapsedMs = () => now;
    now = 1000;
    final done = TugboatReplay.beginNetworkCall(method: 'get', route: '/done');
    done.complete(statusCode: 200);
    final call = TugboatReplay.beginNetworkCall(
      method: 'post',
      route: '/orders/:id',
    );
    now = 1700;

    _navigator(tester).pushNamed('/details');
    expect(_unfinished(), [
      {
        'reason': 'route_change',
        'screen': '/',
        'inFlightCount': 1,
        'requests': [
          {
            'method': 'POST',
            'route': '/orders/:id',
            'inFlightMs': 700,
            'startedOnScreen': '/',
          },
        ],
      },
    ]);
    await tester.pumpAndSettle();
    // The route's capture settling is not another route change.
    expect(_unfinished(), hasLength(1));

    now = 2500;
    _navigator(tester).pop();
    await tester.pumpAndSettle();
    expect(_unfinished(), hasLength(2));
    expect(_unfinished().last['screen'], '/details');
    expect((_unfinished().last['requests']! as List).single, {
      'method': 'POST',
      'route': '/orders/:id',
      'inFlightMs': 1500,
      'startedOnScreen': '/',
    });

    now = 3000;
    call.complete(statusCode: 200);
    final finished = _events(controller.session!, 'network_call').last;
    expect(finished.data['route'], '/orders/:id');
    expect(finished.data['durationMs'], 2000);

    _navigator(tester).pushNamed('/details');
    await tester.pumpAndSettle();
    expect(_unfinished(), hasLength(2));
  });

  testWidgets('one event per trip to the background, before app_backgrounded', (
    tester,
  ) async {
    await _pumpApp(tester);
    final session = TugboatReplay.controller!.session!;
    final call = TugboatReplay.beginNetworkCall(method: 'GET', route: '/a');
    const toBackground = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    _lifecycle(tester, [
      ...toBackground,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await tester.pumpAndSettle();

    expect(_unfinished(), hasLength(1));
    expect(_unfinished().single['reason'], 'app_backgrounded');
    final types = [for (final event in session.events) event.type];
    expect(
      types.indexOf('unfinished_requests'),
      lessThan(types.indexOf('app_backgrounded')),
    );

    call.fail(failure: TugboatNetworkFailure.cancelled);
    _lifecycle(tester, toBackground);
    expect(_unfinished(), hasLength(1));
    _lifecycle(tester, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await tester.pumpAndSettle();
  });

  testWidgets('the session end is recorded once, also through deactivate()', (
    tester,
  ) async {
    await _pumpApp(tester);
    final session = TugboatReplay.controller!.session!;
    final call = TugboatReplay.beginNetworkCall(method: 'GET', route: '/a');
    TugboatReplay.deactivate();
    await tester.pumpAndSettle();

    expect(_unfinished(session).single['reason'], 'session_end');
    final types = [for (final event in session.events) event.type];
    expect(
      types.indexOf('unfinished_requests'),
      lessThan(types.indexOf('session_end')),
    );
    // The session is closed, so it takes no network_call any more.
    call.complete(statusCode: 200);
    expect(_events(session, 'network_call'), isEmpty);
  });

  testWidgets('a new session does not inherit the old one\'s calls', (
    tester,
  ) async {
    await _pumpApp(tester);
    final controller = TugboatReplay.controller!;
    final old = controller.session!;
    final call = TugboatReplay.beginNetworkCall(method: 'GET', route: '/a');
    controller.clear();
    await tester.pumpAndSettle();
    expect(_unfinished(old).single['reason'], 'session_end');

    await controller.endSession();
    expect(controller.session, isNot(same(old)));
    expect(_unfinished(), isEmpty);
    call.complete(statusCode: 200);
  });

  testWidgets('captureUnfinishedRequests: false records none', (tester) async {
    await _pumpApp(
      tester,
      config: _config.copyWith(captureUnfinishedRequests: false),
    );
    final call = TugboatReplay.beginNetworkCall(method: 'GET', route: '/a');
    _navigator(tester).pushNamed('/details');
    await tester.pumpAndSettle();
    expect(_unfinished(), isEmpty);
    call.complete(statusCode: 200);
    expect(
      _events(TugboatReplay.controller!.session!, 'network_call'),
      hasLength(1),
    );
  });
}
