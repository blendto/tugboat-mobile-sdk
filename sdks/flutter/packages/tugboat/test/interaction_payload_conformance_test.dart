// Shared tap vectors (conformance/interaction_payload_vectors.json) that the
// C++ session engine also passes: a tap's `routeKey` and, behind the flag,
// `payload.pressDurationMs` on the interaction event data (BLE-619).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/anchors.dart';
import 'package:tugboat/src/coordinate_space.dart';
import 'package:tugboat/src/interaction_transaction.dart';

import 'helpers/conformance_fixture.dart';

InteractionTransaction _transaction(Map<String, Object?> vector) {
  final tx = InteractionTransaction(
    origin: InteractionOrigin(
      interactionId: 'event-1',
      route: '/checkout',
      routeEpoch: 0,
      routeInstanceId: null,
      navigatorId: null,
      targetAnchor: null,
      captureCoordinate: const TugboatCaptureCoordinate.unavailable(
        unavailableReason: 'no_capture',
      ),
      beforeFrame: null,
      atMs: vector['originAtMs']! as int,
      startPosition: Offset.zero,
      pointerGeneration: 0,
      captureSessionId: null,
    ),
    pointerId: 1,
  );
  tx.gesture = InteractionGesture.values.firstWhere(
    (gesture) => gesture.wireName == vector['gesture'],
  );
  tx.releasedAtMs = vector['releasedAtMs'] as int?;
  final fingerprint = vector['fingerprint'] as String?;
  if (fingerprint != null) {
    tx.targetAnchor = TugboatTargetAnchor(fingerprint: fingerprint);
  }
  tx.targetRouteKey = vector['routeKey'] as String?;
  return tx;
}

void main() {
  final root = findConformanceRoot();
  final doc =
      jsonDecode(
            File(
              '${root.path}/$conformanceInteractionPayloadVectorsFile',
            ).readAsStringSync(),
          )
          as Map<String, Object?>;
  final vectors = (doc['vectors']! as List).cast<Map<String, Object?>>();

  test('shared vectors exist', () {
    expect(vectors.length, greaterThanOrEqualTo(8));
  });

  for (final vector in vectors) {
    test('interaction payload vector ${vector['name']}', () {
      final data = buildInteractionV2Payload(
        _transaction(vector),
        includePressDuration: vector['includePressDuration']! as bool,
      );
      final payload = data['payload'] as Map<String, Object?>?;
      final actual = <String, Object?>{
        if (data.containsKey('routeKey')) 'routeKey': data['routeKey'],
        if (payload != null && payload.containsKey('pressDurationMs'))
          'pressDurationMs': payload['pressDurationMs'],
      };
      expect(actual, vector['expected']);
    });
  }
}
