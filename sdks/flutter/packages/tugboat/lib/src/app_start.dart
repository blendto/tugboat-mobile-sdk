import 'dart:async';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

/// The engine's frame clock: [FrameTiming] timestamps read the same one.
int tugboatFrameClockUs() => Timeline.now;

/// `endPoint` of every `app_start` event: the raster thread finished the frame.
const String _firstFrameRasterized = 'first_frame_rasterized';

/// When the OS started this process, on the wall clock.
typedef TugboatProcessStart = ({int epochUs, bool prewarmed});

/// Measures the cold start: process start (or, when the platform cannot tell,
/// the SDK's first use) to the first rasterized frame. Once per process.
class TugboatColdStartTracker {
  TugboatColdStartTracker._();

  static TugboatColdStartTracker instance = TugboatColdStartTracker._();

  static const MethodChannel channel = MethodChannel('tugboat/app_start');

  /// Replaces the platform's process start in a test.
  @visibleForTesting
  static Future<TugboatProcessStart?> Function()? debugProcessStart;

  /// Stands in for the binding's `firstFrameRasterized` in a test: a test
  /// process keeps one binding across tests.
  @visibleForTesting
  static bool? debugFirstFrameRasterized;

  /// Test/helper: forgets this process's cold start.
  static void resetForTest() {
    instance._stopListening();
    instance = TugboatColdStartTracker._();
    debugProcessStart = null;
    debugFirstFrameRasterized = null;
  }

  /// How often, and for how long, [observeFirstFrame] looks for the binding.
  static const Duration _bindingPoll = Duration(milliseconds: 5);
  static const int _maxBindingPolls = 1000;

  int? _observedUs;
  int? _sdkInitUs;
  Timer? _bindingTimer;
  FrameTiming? _firstFrame;
  bool _armed = false;
  bool _listening = false;
  bool _taken = false;
  late final Completer<Map<String, Object?>?> _result = Completer();
  Future<TugboatProcessStart?>? _processStart;

  /// Notes the first use of the SDK in this process. Only reads a clock.
  void markSdkInit() => _sdkInitUs ??= tugboatFrameClockUs();

  /// Keeps the timing of the app's first frame, so that a host that starts the
  /// SDK only after that frame still gets its cold start. Runs before `main()`:
  /// the host creates the binding, so this waits for it and never creates one.
  /// Gives up after a while, for an isolate that has no binding.
  void observeFirstFrame() {
    if (_observedUs != null) return;
    _observedUs = tugboatFrameClockUs();
    var polls = 0;
    void poll() {
      if (_listenForFirstFrame() || ++polls >= _maxBindingPolls) return;
      _bindingTimer = Timer(_bindingPoll, poll);
    }

    _bindingTimer = Timer(Duration.zero, poll);
  }

  /// False when there is no binding yet.
  bool _listenForFirstFrame() {
    if (_listening || _firstFrame != null) return true;
    final WidgetsBinding binding;
    try {
      binding = WidgetsBinding.instance;
    } catch (_) {
      return false;
    }
    if (!(debugFirstFrameRasterized ?? binding.firstFrameRasterized)) {
      _listening = true;
      binding.addTimingsCallback(_onTimings);
    }
    return true;
  }

  /// Asks for the cold start, whether the app's first frame is still to come or
  /// was seen by [observeFirstFrame]. Does nothing when that frame was drawn
  /// unseen: the start cannot be measured any more.
  void arm() {
    if (_armed) return;
    markSdkInit();
    _listenForFirstFrame();
    final frame = _firstFrame;
    if (!_listening && frame == null) return;
    _armed = true;
    _processStart = _processStartOrNull();
    if (frame != null) unawaited(_complete(frame));
  }

  /// Whether the app's first frame is still to come, or was drawn less than
  /// [window] ago. False when this process's first frame was not observed.
  bool firstFrameWithin(Duration window) {
    final frame = _firstFrame;
    // Frame timings are reported late: a missing one is a frame just drawn.
    if (frame == null) return _listening;
    final finishedUs = frame.timestampInMicroseconds(FramePhase.rasterFinish);
    return tugboatFrameClockUs() - finishedUs <= window.inMicroseconds;
  }

  /// The `data` of this process's cold `app_start` event, once: null when it
  /// was never armed or already taken. Completes with null when neither the
  /// process start nor an earlier use of the SDK is known.
  Future<Map<String, Object?>?>? take() {
    if (!_armed || _taken) return null;
    _taken = true;
    return _result.future;
  }

  void _stopListening() {
    _bindingTimer?.cancel();
    if (!_listening) return;
    _listening = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_listening || timings.isEmpty) return;
    _stopListening();
    final frame = _firstFrame = timings.first;
    if (_armed) unawaited(_complete(frame));
  }

  Future<void> _complete(FrameTiming frame) async {
    final process = await _processStart;
    final finishedUs = frame.timestampInMicroseconds(FramePhase.rasterFinish);
    final sdkInitUs = _sdkInitUs!;
    // Null when the host first used the SDK after its first frame.
    final sdkInitMs = sdkInitUs <= finishedUs
        ? _elapsedMs(sdkInitUs, finishedUs)
        : null;
    final processMs = process == null
        ? null
        : _elapsedMs(
            process.epochUs,
            frame.timestampInMicroseconds(FramePhase.rasterFinishWallTime),
          );
    // The process started before any Dart code ran. A wall clock that was
    // changed during the start can say otherwise.
    final sinceDartMs = _elapsedMs(_observedUs ?? sdkInitUs, finishedUs);
    final fromProcess = processMs != null && processMs >= sinceDartMs;
    final durationMs = fromProcess ? processMs : sdkInitMs;
    if (durationMs == null) {
      _result.complete(null);
      return;
    }
    _result.complete({
      'kind': 'cold',
      'startPoint': fromProcess ? 'process_start' : 'sdk_init',
      'endPoint': _firstFrameRasterized,
      'durationMs': durationMs,
      'sdkInitToFirstFrameMs': ?sdkInitMs,
      if (process?.prewarmed ?? false) 'prewarmed': true,
    });
  }

  /// Never fails: it is not awaited until the first frame, and an error
  /// before that would reach the host app as an uncaught one.
  static Future<TugboatProcessStart?> _processStartOrNull() async {
    try {
      return await (debugProcessStart ?? _readProcessStart)();
    } catch (_) {
      return null;
    }
  }

  static Future<TugboatProcessStart?> _readProcessStart() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    final values = await channel.invokeMapMethod<String, Object?>(
      'getProcessStart',
    );
    final epochUs = values?['epochUs'];
    if (epochUs is! int || epochUs <= 0) return null;
    return (epochUs: epochUs, prewarmed: values?['prewarmed'] == true);
  }
}

/// The plugin's `dartPluginClass`: Flutter's generated registrant calls
/// [registerWith] before the host's `main()`.
class TugboatFirstFrameObserver {
  static void registerWith() =>
      TugboatColdStartTracker.instance.observeFirstFrame();
}

/// Measures warm starts, from two points:
///
/// - `foregroundToFirstFrameMs`: from the first lifecycle change out of the
///   background to the first frame after it. This is the wait for the app.
/// - `durationMs`: from `resumed` to the first frame built after `resumed`.
///   iOS reports `resumed` only after its foreground animation (about 260 ms
///   on an iPhone 12), so this leaves most of the wait out there.
///
/// Both end at the same frame unless one was drawn before `resumed`.
class TugboatWarmStartTracker {
  TugboatWarmStartTracker({required this.emit, required this.nowUs});

  /// Receives the `data` of one warm `app_start` event.
  final void Function(Map<String, Object?> data) emit;
  final int Function() nowUs;

  bool _backgrounded = false;
  bool _listening = false;
  int _foregroundUs = 0;
  int? _resumedUs;
  int? _foregroundFrameMs;

  /// The app went to the background; an unfinished warm start is dropped.
  void backgrounded() {
    stop();
    _backgrounded = true;
  }

  /// The app left the background but is not resumed yet (`inactive`): frames
  /// can already be drawn.
  void enteringForeground() {
    if (!_backgrounded) return;
    _backgrounded = false;
    _foregroundUs = nowUs();
    _resumedUs = null;
    _foregroundFrameMs = null;
    _listening = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void resumed() {
    enteringForeground();
    if (!_listening || _resumedUs != null) return;
    _resumedUs = nowUs();
    // The frame Flutter draws on coming back may already be out. Ask for one,
    // so that the measured frame is not the first one the user happens to
    // cause later.
    SchedulerBinding.instance.scheduleFrame();
  }

  void stop() {
    _backgrounded = false;
    if (!_listening) return;
    _listening = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      if (!_listening) return;
      final buildStartUs = timing.timestampInMicroseconds(
        FramePhase.buildStart,
      );
      if (buildStartUs < _foregroundUs) continue;
      final finishedUs = timing.timestampInMicroseconds(
        FramePhase.rasterFinish,
      );
      final foregroundFrameMs = _foregroundFrameMs ??= _elapsedMs(
        _foregroundUs,
        finishedUs,
      );
      final resumedUs = _resumedUs;
      if (resumedUs == null || buildStartUs < resumedUs) continue;
      stop();
      emit({
        'kind': 'warm',
        'startPoint': 'app_resumed',
        'endPoint': _firstFrameRasterized,
        'durationMs': _elapsedMs(resumedUs, finishedUs),
        'foregroundToFirstFrameMs': foregroundFrameMs,
      });
    }
  }
}

int _elapsedMs(int fromUs, int toUs) => ((toUs - fromUs) / 1000).round();
