import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:tugboat/tugboat.dart';

/// Error tracking demo, from `--dart-define=TUGBOAT_ERROR_DEMO=true`.
///
/// Turns capture on with `errorTracking: TugboatErrorTracking(autocapture:
/// true)`, logs every recorded `error` event as `TUGBOAT_ERROR_EVENT` followed by its JSON
/// and shows buttons on the home screen that raise handled and unhandled
/// errors. Error tracking stays off in the normal example.
const bool errorDemoEnabled = bool.fromEnvironment('TUGBOAT_ERROR_DEMO');

/// A collector the demo never reaches unless `TUGBOAT_COLLECTOR_URL` is set:
/// the collector does not accept `error` yet. It still gives the SDK its
/// collector sink, which keeps a fatal error on disk for the next launch.
Future<TugboatCollectorConfig> errorDemoCollector() =>
    TugboatCollectorHost.fromPlatform(
      apiKey: 'error-demo',
      baseUrl: 'http://127.0.0.1:9',
      productionProfile: false,
    );

/// Stands in for Crashlytics or Sentry, installed before Tugboat: it logs
/// what it receives, so the run shows the earlier handlers still fire. An
/// error whose message says `fatal` ends the process from inside the handler,
/// as a crash reporter configured to exit would.
void installErrorDemoHandlers() {
  final previousFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    debugPrint('DEMO_PREVIOUS_HANDLER flutter_error: ${details.exception}');
    if ('${details.exception}'.contains('fatal')) exit(1);
    previousFlutter?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('DEMO_PREVIOUS_HANDLER platform_dispatcher: $error');
    return true;
  };
}

/// Logs each `error` event the SDK records.
class ErrorDemoLogSink implements TugboatCaptureSinkFactory {
  const ErrorDemoLogSink();

  @override
  TugboatSessionCaptureSink create(TugboatSinkSessionContext context) =>
      _ErrorLogSink();
}

class _ErrorLogSink implements TugboatSessionCaptureSink {
  @override
  void accept(TugboatCaptureEnvelope envelope) {
    final event = envelope.event;
    if (event == null || event.type != 'error') return;
    // Logcat cuts long lines: each stack is shortened to its first 3 lines
    // here (the event itself keeps up to 128).
    final json = event.toJson();
    final data = Map<String, Object?>.of(json['data'] as Map<String, Object?>);
    data['exceptions'] = [
      for (final exception in data['exceptions'] as List)
        _shortStack(exception as Map<String, Object?>),
    ];
    debugPrint('TUGBOAT_ERROR_EVENT ${jsonEncode({...json, 'data': data})}');
  }

  Map<String, Object?> _shortStack(Map<String, Object?> exception) {
    final stack = exception['stacktrace'] as Map<String, Object?>?;
    if (stack == null) return exception;
    final raw = stack['raw'] as String;
    final lines = raw.split('\n');
    return {
      ...exception,
      'stacktrace': {
        'type': stack['type'],
        'raw': '${lines.take(3).join('\n')}\n... (${lines.length - 1} lines)',
      },
    };
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<void> finish() async {}

  @override
  Future<void> flush() async {}

  @override
  Future<void> start(TugboatSinkSessionContext context) async {}
}

/// Buttons that raise each kind of error.
class ErrorDemoSection extends StatelessWidget {
  const ErrorDemoSection({super.key});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton(
          onPressed: () {
            try {
              <int>[].first;
            } catch (error, stack) {
              TugboatReplay.captureException(
                error,
                stackTrace: stack,
                properties: {'source': 'error_demo', 'attempt': 1},
              );
            }
          },
          child: const Text('Handled error'),
        ),
        FilledButton.tonal(
          // Thrown in a gesture callback: reaches FlutterError.onError.
          onPressed: () => throw StateError('demo unhandled tap error'),
          child: const Text('Unhandled (Flutter)'),
        ),
        FilledButton.tonal(
          // An uncaught async error: reaches PlatformDispatcher.onError.
          onPressed: () => unawaited(
            Future<void>.delayed(
              Duration.zero,
              () => throw const FormatException('demo unhandled async error'),
            ),
          ),
          child: const Text('Unhandled (async)'),
        ),
        OutlinedButton(
          // The previous handler exits: Tugboat's on-disk copy survives.
          onPressed: () => throw StateError('demo fatal error'),
          child: const Text('Fatal (exits)'),
        ),
      ],
    );
  }
}
