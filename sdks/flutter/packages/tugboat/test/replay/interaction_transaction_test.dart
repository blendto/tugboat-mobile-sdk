import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/tugboat.dart';
import 'package:tugboat/src/interaction_transaction.dart';

import '../helpers/replay_coherence_harness.dart';

Map<String, Object?> _roundTrip(Map<String, Object?> json) =>
    Map<String, Object?>.from(jsonDecode(jsonEncode(json)) as Map);

void expectInteractionV2Contract(TugboatEvent event) {
  expect(event.type, 'interaction');
  expect(event.stream, TugboatEventStream.semantic);
  expect(event.result, isNull);
  final data = event.data;
  _expectInteractionEnvelope(data);
  _expectInteractionPayload(data);
  final encoded = utf8.encode(jsonEncode(event.toJson()));
  expect(encoded.length, lessThan(700));
}

void _expectInteractionEnvelope(Map<String, Object?> data) {
  expect(data['interactionSchema'], tugboatInteractionSchemaVersion);
  expect(data.containsKey('origin'), isFalse);
  expect(data.containsKey('result'), isFalse);
  expect(data.containsKey('attribution'), isFalse);
  expect(data.containsKey('evidenceEventIds'), isFalse);
  expect(data.containsKey('interactionId'), isFalse);
  expect(data.containsKey('stateAnchor'), isFalse);
  expect(data.containsKey('targetAnchor'), isFalse);
  expect(data.containsKey('position'), isFalse);
  if (data.containsKey('targetFingerprint')) {
    expect(data['targetFingerprint'], isA<String>());
  }
}

void _expectInteractionPayload(Map<String, Object?> data) {
  final gesture = data['gesture'];
  if (gesture == 'cancelled') {
    expect(data.containsKey('payload'), isFalse);
    return;
  }
  if (data.containsKey('payload')) {
    _expectPayloadForGesture(
      gesture,
      Map<String, Object?>.from(data['payload']! as Map),
    );
  }
}

void _expectPayloadForGesture(Object? gesture, Map<String, Object?> payload) {
  _expectPayloadPosition(payload);
  if (_isMotionGesture(gesture)) _expectPayloadDelta(payload);
  if (_isZoomGesture(gesture)) _expectPayloadScale(payload);
  if (gesture == 'scroll') _expectPayloadScrollOffsets(payload);
}

void _expectPayloadPosition(Map<String, Object?> payload) {
  if (!payload.containsKey('position')) return;
  final position = Map<String, Object?>.from(payload['position']! as Map);
  expect(position['xNorm'], isA<num>());
  expect(position['yNorm'], isA<num>());
  expect(position.containsKey('normalizedX'), isFalse);
}

bool _isMotionGesture(Object? gesture) =>
    gesture == 'swipe' || gesture == 'pan' || _isZoomGesture(gesture);

bool _isZoomGesture(Object? gesture) =>
    gesture == 'zoom_in' || gesture == 'zoom_out';

void _expectPayloadDelta(Map<String, Object?> payload) {
  if (!payload.containsKey('delta')) return;
  final delta = Map<String, Object?>.from(payload['delta']! as Map);
  expect(delta['xNorm'], isA<num>());
  expect(delta['yNorm'], isA<num>());
}

void _expectPayloadScale(Map<String, Object?> payload) {
  if (payload.containsKey('scale')) expect(payload['scale'], isA<num>());
}

void _expectPayloadScrollOffsets(Map<String, Object?> payload) {
  if (payload.containsKey('startOffset')) {
    expect(payload['startOffset'], isA<num>());
  }
  if (payload.containsKey('endOffset')) {
    expect(payload['endOffset'], isA<num>());
  }
}

extension on TugboatSession {
  List<TugboatEvent> semanticOfType(String type) => events
      .where((e) => e.type == type && e.stream == TugboatEventStream.semantic)
      .toList(growable: false);

  List<TugboatEvent> ofStream(TugboatEventStream stream) =>
      events.where((e) => e.stream == stream).toList(growable: false);
}

void main() {
  group('Interaction publication defaults', () {
    test('controller recordings emit canonical interactions', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(8, 8));
      harness.controller.recordPointerUp(const Offset(8, 8));
      await harness.flushScheduler();

      final events = harness.controller.session!.events;
      expect(events.where((event) => event.type == 'interaction'), isNotEmpty);
    });
  });

  group('InteractionTransaction origin freeze (U1)', () {
    test('publication target anchor matches scroll vs tap resolution', () {
      const path = 'Scaffold#0/FilledButton#0';
      const tapTarget = TugboatTargetAnchor(
        fingerprint: 'tap-target',
        canonicalPath: path,
      );
      const scrollTarget = TugboatTargetAnchor(
        fingerprint: 'scroll-target',
        canonicalPath: 'ListView#0',
      );
      const origin = InteractionOrigin(
        interactionId: 'interaction-scroll',
        route: '/home',
        routeEpoch: 1,
        routeInstanceId: 'route-1',
        navigatorId: 'navigator-1',
        targetAnchor: tapTarget,
        captureCoordinate: TugboatCaptureCoordinate.unavailable(
          unavailableReason: 'boundary_unavailable',
        ),
        beforeFrame: null,
        atMs: 1,
        startPosition: Offset.zero,
        pointerGeneration: 1,
        captureSessionId: 'session-1',
      );

      final tapTx = InteractionTransaction(origin: origin, pointerId: 1);
      expect(interactionPublicationTargetAnchor(tapTx), tapTarget);

      final scrollTx = InteractionTransaction(origin: origin, pointerId: 2)
        ..gesture = InteractionGesture.scroll
        ..scrollTargetAnchor = scrollTarget;
      expect(interactionPublicationTargetAnchor(scrollTx), scrollTarget);
    });

    test('explicit origin target supplies the interaction fingerprint', () {
      const origin = InteractionOrigin(
        interactionId: 'interaction-1',
        route: '/origin',
        routeEpoch: 1,
        routeInstanceId: 'route-1',
        navigatorId: 'navigator-1',
        targetAnchor: TugboatTargetAnchor(fingerprint: 'origin-target'),
        captureCoordinate: TugboatCaptureCoordinate.unavailable(
          unavailableReason: 'boundary_unavailable',
        ),
        beforeFrame: null,
        atMs: 1,
        startPosition: Offset.zero,
        pointerGeneration: 1,
        captureSessionId: 'session-1',
      );

      final tx = InteractionTransaction(origin: origin, pointerId: 1);

      expect(
        buildInteractionV2Payload(tx)['targetFingerprint'],
        'origin-target',
      );
    });

    // BLE-743: inside the route-settle window the route has no frame yet; the
    // position comes from the capture boundary and beforeFrame stays absent.
    InteractionOrigin settleWindowOrigin(TugboatCaptureCoordinate coordinate) =>
        InteractionOrigin(
          interactionId: 'interaction-settle',
          route: '/cart',
          routeEpoch: 2,
          routeInstanceId: 'route-2',
          navigatorId: 'navigator-1',
          targetAnchor: null,
          captureCoordinate: coordinate,
          beforeFrame: null,
          atMs: 1,
          startPosition: const Offset(40, 60),
          pointerGeneration: 1,
          captureSessionId: 'session-1',
        );

    test('missing frame keeps the position, endPosition and delta', () {
      final coordinate = buildCaptureCoordinate(
        globalX: 40,
        globalY: 60,
        boundaryOriginX: 0,
        boundaryOriginY: 0,
        boundaryWidth: 100,
        boundaryHeight: 200,
        framePixelWidth: 0,
        framePixelHeight: 0,
        frameId: null,
        boundaryTransformGeneration: 1,
      );
      expect(coordinate.unavailableReason, 'missing_frame');

      final tap = InteractionTransaction(
        origin: settleWindowOrigin(coordinate),
        pointerId: 1,
      );
      final tapData = buildInteractionV2Payload(tap);
      expect(tapData['payload'], {
        'position': {'xNorm': 0.4, 'yNorm': 0.3},
      });
      expect(tap.origin.beforeFrame, isNull);

      final swipe =
          InteractionTransaction(
              origin: settleWindowOrigin(coordinate),
              pointerId: 1,
            )
            ..gesture = InteractionGesture.swipe
            ..endPosition = const Offset(40, 160);
      final payload = Map<String, Object?>.from(
        buildInteractionV2Payload(swipe)['payload']! as Map,
      );
      expect(payload['position'], {'xNorm': 0.4, 'yNorm': 0.3});
      expect(payload['endPosition'], {'xNorm': 0.4, 'yNorm': 0.8});
      final delta = payload['delta']! as Map;
      expect(delta['xNorm'], 0);
      expect(delta['yNorm'], closeTo(0.5, 1e-9));
    });

    test('a frame with no raster size keeps no position', () {
      final coordinate = buildCaptureCoordinate(
        globalX: 40,
        globalY: 60,
        boundaryOriginX: 0,
        boundaryOriginY: 0,
        boundaryWidth: 100,
        boundaryHeight: 200,
        framePixelWidth: 0,
        framePixelHeight: 0,
        frameId: 'frame-1',
        boundaryTransformGeneration: 1,
      );
      expect(coordinate.unavailableReason, 'missing_frame');
      expect(
        buildInteractionV2Payload(
          InteractionTransaction(
            origin: settleWindowOrigin(coordinate),
            pointerId: 1,
          ),
        ).containsKey('payload'),
        isFalse,
      );
    });

    test('outside the boundary or without a boundary keeps no position', () {
      final outside = buildCaptureCoordinate(
        globalX: 140,
        globalY: 60,
        boundaryOriginX: 0,
        boundaryOriginY: 0,
        boundaryWidth: 100,
        boundaryHeight: 200,
        framePixelWidth: 0,
        framePixelHeight: 0,
        frameId: null,
        boundaryTransformGeneration: 1,
      );
      expect(outside.unavailableReason, 'outside_boundary');
      expect(
        buildInteractionV2Payload(
          InteractionTransaction(
            origin: settleWindowOrigin(outside),
            pointerId: 1,
          ),
        ).containsKey('payload'),
        isFalse,
      );
      const unknown = TugboatCaptureCoordinate.unavailable(
        unavailableReason: 'boundary_unavailable',
      );
      expect(
        buildInteractionV2Payload(
          InteractionTransaction(
            origin: settleWindowOrigin(unknown),
            pointerId: 1,
          ),
        ).containsKey('payload'),
        isFalse,
      );
    });

    test('pan payload omits scroll fields even when offsets are set', () {
      const origin = InteractionOrigin(
        interactionId: 'interaction-pan',
        route: '/origin',
        routeEpoch: 1,
        routeInstanceId: 'route-1',
        navigatorId: 'navigator-1',
        targetAnchor: TugboatTargetAnchor(fingerprint: 'origin-target'),
        captureCoordinate: TugboatCaptureCoordinate(
          sourceSpace: TugboatCoordinateSourceSpace.globalLogical,
          boundaryOriginX: 0,
          boundaryOriginY: 0,
          boundaryWidth: 100,
          boundaryHeight: 100,
          localX: 10,
          localY: 10,
          normalizedX: 0.1,
          normalizedY: 0.1,
          framePixelWidth: 100,
          framePixelHeight: 100,
          effectiveScaleX: 1,
          effectiveScaleY: 1,
          frameId: 'frame-1',
          boundaryTransformGeneration: 1,
        ),
        beforeFrame: null,
        atMs: 1,
        startPosition: Offset(10, 10),
        pointerGeneration: 1,
        captureSessionId: 'session-1',
      );

      final tx = InteractionTransaction(origin: origin, pointerId: 1)
        ..gesture = InteractionGesture.pan
        ..endPosition = const Offset(10, 40)
        ..pointerCount = 2
        ..scrollStartOffset = 0
        ..scrollEndOffset = 80
        ..overscrollCount = 1;

      final payload = Map<String, Object?>.from(
        buildInteractionV2Payload(tx)['payload']! as Map,
      );
      expect(payload.containsKey('endPosition'), isTrue);
      expect(payload.containsKey('pointerCount'), isTrue);
      expect(payload.containsKey('startOffset'), isFalse);
      expect(payload.containsKey('endOffset'), isFalse);
      expect(payload.containsKey('overscrollCount'), isFalse);
    });

    test(
      'origin screen/component survive route mutation before pointer-up',
      () async {
        final harness = ReplayCoherenceHarness();
        await harness.setUp();
        addTearDown(harness.dispose);

        harness.controller.debugSetCurrentRoute('/origin');

        harness.controller.recordPointerDown(const Offset(12, 34));
        await harness.controller.route('route_push', harness.route('/dest'));
        await harness.flushScheduler();
        harness.controller.recordPointerUp(const Offset(12, 34));
        await harness.flushScheduler();

        final interaction = harness.controller.session!
            .semanticOfType('interaction')
            .single;
        expectInteractionV2Contract(interaction);
        expect(interaction.data['route'], '/origin');
        expect(interaction.data.containsKey('targetFingerprint'), isFalse);
      },
    );

    test('lifecycle cancel finalizes without stranded transaction', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(4, 4));
      harness.controller.recordPointerCancel(const Offset(4, 4));
      await harness.flushScheduler();

      final interactions = harness.controller.session!.semanticOfType(
        'interaction',
      );
      expect(interactions, hasLength(1));
      expect(interactions.single.data['gesture'], 'cancelled');
      expectInteractionV2Contract(interactions.single);
    });

    test('swipe terminal path clears causal route state', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(4, 4));
      await harness.controller.route('route_push', harness.route('/next'));
      expect(harness.controller.debugCausalRouteCaptureCount, 1);

      harness.controller.markPendingTapAsSwipe(0);
      harness.controller.recordPointerUp(const Offset(80, 4));

      expect(harness.controller.debugCausalRouteCaptureCount, 0);
      expect(harness.controller.debugCausalRouteSupersededInteractionCount, 0);
    });

    test('pointer cancel clears causal route state', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(4, 4));
      await harness.controller.route('route_push', harness.route('/next'));
      expect(harness.controller.debugCausalRouteCaptureCount, 1);

      harness.controller.recordPointerCancel(const Offset(4, 4));

      expect(harness.controller.debugCausalRouteCaptureCount, 0);
      expect(harness.controller.debugCausalRouteSupersededInteractionCount, 0);
    });

    test('duplicate pointer-down cancels prior and keeps one tap', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(10, 10));
      harness.controller.recordPointerDown(const Offset(20, 20));
      harness.controller.recordPointerUp(const Offset(20, 20));
      await harness.flushScheduler();

      final interactions = harness.controller.session!.semanticOfType(
        'interaction',
      );
      expect(interactions, hasLength(2));
      expect(
        interactions.map((e) => e.data['gesture']),
        containsAll(['cancelled', 'tap']),
      );
      final tap = interactions.singleWhere((e) => e.data['gesture'] == 'tap');
      expectInteractionV2Contract(tap);
      if (tap.data.containsKey('payload')) {
        final payload = Map<String, Object?>.from(tap.data['payload']! as Map);
        if (payload.containsKey('position')) {
          final position = Map<String, Object?>.from(
            payload['position']! as Map,
          );
          expect(position['xNorm'], isA<num>());
        }
      }
    });

    test(
      'lifecycle clear of released claim publishes cancelled interaction',
      () async {
        final harness = ReplayCoherenceHarness(
          interactionClaimWindow: const Duration(milliseconds: 1250),
        );
        await harness.setUp();
        addTearDown(harness.dispose);

        harness.controller.recordPointerDown(const Offset(4, 4));
        harness.controller.recordPointerUp(const Offset(4, 4));
        // Still reconciling — backgrounding must terminalize the released tx.
        harness.controller.recordAppLifecycleState(AppLifecycleState.paused);
        await harness.flushScheduler();

        final cancelled = harness.controller.session!
            .semanticOfType('interaction')
            .where((e) => e.data['gesture'] == 'cancelled');
        expect(cancelled, isNotEmpty);
        expectInteractionV2Contract(cancelled.last);
        expect(cancelled.last.data['gesture'], 'cancelled');
      },
    );
  });

  group('Delayed reconciliation (U2)', () {
    test(
      'delayed route within claim window attributes as delayed_likely',
      () async {
        final harness = ReplayCoherenceHarness(
          interactionClaimWindow: const Duration(milliseconds: 1250),
        );
        await harness.setUp();
        addTearDown(harness.dispose);

        harness.controller.recordPointerDown(const Offset(12, 34));
        harness.controller.recordPointerUp(const Offset(12, 34));
        await harness.pumpMicrotasks();

        harness.scheduler.advance(const Duration(milliseconds: 500));
        await harness.controller.route('route_push', harness.route('/delayed'));
        await harness.flushScheduler();

        final change = harness.controller.session!
            .ofType('route_change')
            .lastWhere((e) => e.data['route'] == '/delayed');
        expect(change.data['navigationOrigin'], 'interaction');
        expect(change.data['causeOutcome'], 'claimed');
        expect(change.data['interactionAttribution'], 'delayed_likely');
        expect(change.data['causedByInteractionId'], isNotNull);
        expect(
          change.data['causeEventId'],
          change.data['causedByInteractionId'],
        );

        final interaction = harness.controller.session!
            .semanticOfType('interaction')
            .single;
        expectInteractionV2Contract(interaction);
      },
    );

    test('route after claim window remains automatic', () async {
      final harness = ReplayCoherenceHarness(
        interactionClaimWindow: const Duration(milliseconds: 1250),
      );
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(12, 34));
      harness.controller.recordPointerUp(const Offset(12, 34));
      await harness.pumpMicrotasks();

      harness.scheduler.advance(const Duration(milliseconds: 1300));
      await harness.pumpMicrotasks();
      await harness.controller.route('route_push', harness.route('/late'));
      await harness.flushScheduler();

      final change = harness.controller.session!
          .ofType('route_change')
          .lastWhere((e) => e.data['route'] == '/late');
      expect(change.data['navigationOrigin'], 'automatic_or_unknown');
      expect(change.data['causeEventId'], isNull);
      expect(change.data['causedByInteractionId'], isNull);
    });

    test('two rapid taps cannot claim the same route twice', () async {
      final harness = ReplayCoherenceHarness(
        interactionClaimWindow: const Duration(milliseconds: 1250),
      );
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(10, 10), pointer: 1);
      harness.controller.recordPointerUp(const Offset(10, 10), pointer: 1);
      harness.controller.recordPointerDown(const Offset(20, 20), pointer: 2);
      harness.controller.recordPointerUp(const Offset(20, 20), pointer: 2);

      await harness.controller.route('route_push', harness.route('/only-one'));
      await harness.flushScheduler();

      final change = harness.controller.session!
          .ofType('route_change')
          .lastWhere((e) => e.data['route'] == '/only-one');
      expect(change.data['navigationOrigin'], 'automatic_or_unknown');
      expect(change.data['causeOutcome'], 'competing');
      expect(change.data['causeEventId'], isNull);
    });
  });

  group('Gesture classification (U3)', () {
    test('swipe emits zero semantic taps and one interaction', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(10, 100));
      harness.controller.markPendingTapAsSwipe(0);
      harness.controller.recordPointerUp(const Offset(10, 40));
      await harness.flushScheduler();

      final interactions = harness.controller.session!.semanticOfType(
        'interaction',
      );
      expect(interactions, hasLength(1));
      expect(interactions.single.data['gesture'], anyOf('swipe', 'scroll'));
      expectInteractionV2Contract(interactions.single);
    });

    test('sub-slop movement remains one tap interaction', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(10, 10));
      harness.controller.recordPointerUp(const Offset(12, 11));
      await harness.flushScheduler();

      final interactions = harness.controller.session!.semanticOfType(
        'interaction',
      );
      expect(interactions, hasLength(1));
      expect(interactions.single.data['gesture'], 'tap');
    });

    test('two-pointer pinch-out publishes one zoom_in interaction', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(40, 100), pointer: 1);
      harness.controller.recordPointerDown(const Offset(80, 100), pointer: 2);
      harness.controller.markPendingScaleGesture(
        pointer: 1,
        gesture: InteractionGesture.zoomIn,
        scale: 1.8,
        pointerCount: 2,
      );
      harness.controller.suppressPendingPointer(2);
      harness.controller.recordPointerUp(const Offset(20, 100), pointer: 1);
      await harness.flushScheduler();

      final interactions = harness.controller.session!.semanticOfType(
        'interaction',
      );
      expect(interactions, hasLength(1));
      expect(interactions.single.data['gesture'], 'zoom_in');
      expectInteractionV2Contract(interactions.single);
      final payload = Map<String, Object?>.from(
        interactions.single.data['payload']! as Map,
      );
      expect(payload['scale'], 1.8);
      expect(payload['pointerCount'], 2);
    });

    test('two-pointer pinch-in publishes one zoom_out interaction', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(20, 100), pointer: 1);
      harness.controller.recordPointerDown(const Offset(120, 100), pointer: 2);
      harness.controller.markPendingScaleGesture(
        pointer: 1,
        gesture: InteractionGesture.zoomOut,
        scale: 0.5,
        pointerCount: 2,
      );
      harness.controller.suppressPendingPointer(2);
      harness.controller.recordPointerUp(const Offset(50, 100), pointer: 1);
      await harness.flushScheduler();

      final interactions = harness.controller.session!.semanticOfType(
        'interaction',
      );
      expect(interactions, hasLength(1));
      expect(interactions.single.data['gesture'], 'zoom_out');
      expectInteractionV2Contract(interactions.single);
    });

    test('two-pointer translation publishes one pan interaction', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(40, 40), pointer: 1);
      harness.controller.recordPointerDown(const Offset(80, 40), pointer: 2);
      harness.controller.markPendingScaleGesture(
        pointer: 1,
        gesture: InteractionGesture.pan,
        scale: 1,
        pointerCount: 2,
      );
      harness.controller.suppressPendingPointer(2);
      harness.controller.recordPointerUp(const Offset(40, 120), pointer: 1);
      await harness.flushScheduler();

      final interactions = harness.controller.session!.semanticOfType(
        'interaction',
      );
      expect(interactions, hasLength(1));
      expect(interactions.single.data['gesture'], 'pan');
      expectInteractionV2Contract(interactions.single);
      final payload = Map<String, Object?>.from(
        interactions.single.data['payload']! as Map,
      );
      expect(payload['pointerCount'], 2);
      expect(payload.containsKey('scale'), isFalse);
    });
  });

  group('Canonical publish and diagnostic isolation (U4)', () {
    test('serialization round-trip preserves facts-only v2 payload', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      harness.controller.recordPointerDown(const Offset(8, 8));
      harness.controller.recordPointerUp(const Offset(8, 8));
      await harness.flushScheduler();

      final interaction = harness.controller.session!
          .semanticOfType('interaction')
          .single;
      final json = _roundTrip(interaction.toJson());
      expect(json['type'], 'interaction');
      expect(json['stream'], tugboatEventStreamSemantic);
      final data = Map<String, Object?>.from(json['data']! as Map);
      expect(data['interactionSchema'], tugboatInteractionSchemaVersion);
      expect(data.containsKey('origin'), isFalse);
      expect(data.containsKey('result'), isFalse);
      expect(data.containsKey('attribution'), isFalse);
      expect(data.containsKey('evidenceEventIds'), isFalse);
      expect(data['gesture'], 'tap');
    });

    test('ten gestures publish ten canonical semantic interactions', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      for (var i = 0; i < 10; i++) {
        final point = Offset(10.0 + i, 10.0);
        harness.controller.recordPointerDown(point);
        harness.controller.recordPointerUp(point);
      }
      await harness.flushScheduler();

      expect(
        harness.controller.session!.semanticOfType('interaction'),
        hasLength(10),
      );
    });

    test('capture diagnostics use diagnostic stream', () async {
      final harness = ReplayCoherenceHarness();
      await harness.setUp();
      addTearDown(harness.dispose);

      final request = harness.controller.debugRequestCapture(
        trigger: TugboatFrameTrigger.manual,
        force: true,
      );
      await request.resolution;
      await harness.flushScheduler();

      final diagnostics = harness.controller.session!.ofType(
        'capture_diagnostic',
      );
      expect(diagnostics, isNotEmpty);
      expect(
        diagnostics.every((e) => e.stream == TugboatEventStream.diagnostic),
        isTrue,
      );
      expect(
        harness.controller.session!
            .ofStream(TugboatEventStream.semantic)
            .where((e) => e.type == 'capture_diagnostic'),
        isEmpty,
      );
    });

    test(
      'route and state evidence are not semantic enrichment peers',
      () async {
        final harness = ReplayCoherenceHarness();
        await harness.setUp();
        addTearDown(harness.dispose);

        harness.controller.recordPointerDown(const Offset(8, 8));
        await harness.controller.route('route_push', harness.route('/dest'));
        harness.controller.recordPointerUp(const Offset(8, 8));
        await harness.flushScheduler();

        final routes = harness.controller.session!.ofType('route_change');
        expect(routes, isNotEmpty);
        expect(
          routes.every((e) => e.stream == TugboatEventStream.evidence),
          isTrue,
        );
        expect(routes.every((e) => !e.isEnrichmentCandidate), isTrue);

        final semantic = harness.controller.session!.ofStream(
          TugboatEventStream.semantic,
        );
        expect(semantic.where((e) => e.type == 'route_change'), isEmpty);
        expect(semantic.where((e) => e.type == 'interaction'), hasLength(1));
        expect(
          semantic
              .singleWhere((e) => e.type == 'interaction')
              .isEnrichmentCandidate,
          isTrue,
        );
      },
    );
  });
}
