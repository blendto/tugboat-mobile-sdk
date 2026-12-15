// `TugboatEvidenceRecorder.recordError` around the shared `error` rules
// (BLE-651). The rules themselves are pinned by conformance/evidence/error/,
// which conformance_fixtures_test.dart runs; this covers what the fixtures do
// not: the screen, session admission, and never throwing.
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/error_event.dart';
import 'package:tugboat/src/evidence_recorder.dart';
import 'package:tugboat/src/models.dart';

void main() {
  late List<TugboatEvent> events;
  late TugboatEvidenceRecorder recorder;

  const exception = TugboatErrorException(
    type: 'StateError',
    value: 'Bad state: no element',
    mechanism: TugboatErrorMechanism(type: 'manual', handled: true),
    rawStack: '#0      main (package:app/main.dart:10:3)\n',
  );

  setUp(() {
    events = [];
    recorder = TugboatEvidenceRecorder(
      appendEvidence: events.add,
      nextEventId: (prefix) => '$prefix-${events.length}',
      nowMs: () => 250,
    );
  });

  void bind() => recorder.bindSession(
    TugboatSession(
      id: 'session-1',
      startedAt: DateTime.utc(2026, 12, 15),
      platform: 'android',
      viewport: const TugboatRect(0, 0, 412, 915),
    ),
  );

  test('records an error event on the evidence stream with the screen', () {
    bind();
    recorder.recordError(
      level: TugboatErrorLevel.fatal,
      exceptions: const [exception],
      buildId: 'b1',
      screen: '/checkout',
    );

    final event = events.single;
    expect(event.type, 'error');
    expect(event.stream, TugboatEventStream.evidence);
    expect(event.atMs, 250);
    expect(event.data, {
      'level': 'fatal',
      'exceptions': [
        {
          'type': 'StateError',
          'value': 'Bad state: no element',
          'mechanism': {'type': 'manual', 'handled': true},
          'stacktrace': {
            'type': 'raw',
            'raw': '#0      main (package:app/main.dart:10:3)\n',
          },
        },
      ],
      'buildId': 'b1',
      'screen': '/checkout',
      'properties': <String, Object?>{},
      'capture': {
        'messages': 'keep',
        'truncated': false,
        'droppedExceptions': 0,
        'droppedProperties': 0,
      },
    });
  });

  test('records nothing without a session or after close', () {
    recorder.recordError(
      level: TugboatErrorLevel.error,
      exceptions: const [exception],
    );
    expect(events, isEmpty);
    expect(recorder.healthSnapshot().lastDropReason, 'no_active_session');

    bind();
    recorder.close();
    recorder.recordError(
      level: TugboatErrorLevel.error,
      exceptions: const [exception],
    );
    expect(events, isEmpty);
  });

  test('records nothing when no exception has a type', () {
    bind();
    recorder.recordError(
      level: TugboatErrorLevel.error,
      exceptions: const [
        TugboatErrorException(
          type: '  ',
          mechanism: TugboatErrorMechanism(type: 'manual', handled: true),
        ),
      ],
    );
    expect(events, isEmpty);
    expect(recorder.healthSnapshot().lastDropReason, 'invalid_error');
  });

  test('a failing sink never throws to the caller', () {
    recorder = TugboatEvidenceRecorder(
      appendEvidence: (_) => throw StateError('sink failed'),
      nextEventId: (prefix) => '$prefix-0',
      nowMs: () => 0,
    );
    bind();
    expect(
      () => recorder.recordError(
        level: TugboatErrorLevel.error,
        exceptions: const [exception],
      ),
      returnsNormally,
    );
    expect(recorder.healthSnapshot().lastDropReason, 'record_failed');
  });
}
