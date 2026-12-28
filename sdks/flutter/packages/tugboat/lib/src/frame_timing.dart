import 'dart:collection';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

/// Why a `frame_timing` window was closed.
enum TugboatFrameWindowReason {
  routeChange('route_change'),
  appBackgrounded('app_backgrounded'),
  sessionEnd('session_end');

  const TugboatFrameWindowReason(this.wireName);

  final String wireName;
}

/// Upper bounds (inclusive, microseconds) of the duration buckets. A last
/// bucket counts everything above. They are plain histogram edges, placed on
/// common frame periods (120, 90, 60, 40 and 30 Hz) and then on round values.
const List<int> tugboatFrameBucketBoundsUs = [
  4000,
  8333,
  11111,
  16667,
  25000,
  33333,
  50000,
  100000,
  250000,
  500000,
  700000,
  1000000,
];

/// Sum, maximum and histogram of one duration over a window.
class _DurationStats {
  int _sumUs = 0;
  int _maxUs = 0;
  final List<int> _buckets = List<int>.filled(
    tugboatFrameBucketBoundsUs.length + 1,
    0,
  );

  void add(int us) {
    _sumUs += us;
    if (us > _maxUs) _maxUs = us;
    var i = 0;
    while (i < tugboatFrameBucketBoundsUs.length &&
        us > tugboatFrameBucketBoundsUs[i]) {
      i++;
    }
    _buckets[i]++;
  }

  void reset() {
    _sumUs = 0;
    _maxUs = 0;
    _buckets.fillRange(0, _buckets.length, 0);
  }

  Map<String, Object?> toJson() => {
    'sumUs': _sumUs,
    'maxUs': _maxUs,
    'buckets': List<int>.of(_buckets),
  };
}

/// Aggregates the engine's [FrameTiming]s into one window per screen.
///
/// The engine reports timings in batches (about once a second in release
/// builds), so a route change does not close the window at once: it queues a
/// boundary, and each frame goes to the screen that was visible when its build
/// started. Nothing runs, and nothing is emitted, while no frame is drawn.
/// A window has no time limit: the collector counts every event as session
/// activity, so an idle screen with a looping animation must send nothing.
/// Per frame it only adds to preallocated counters.
class TugboatFrameTimingRecorder {
  TugboatFrameTimingRecorder({required this.emit, required this.nowUs});

  /// Receives the `data` of one `frame_timing` event.
  final void Function(Map<String, Object?> data) emit;

  /// The engine's frame clock (`Timeline.now`), in microseconds.
  final int Function() nowUs;

  bool _active = false;
  int _beganUs = 0;

  /// Frame clock at session `atMs` 0.
  int _originUs = 0;
  String? _route;
  final Queue<({int atUs, String? route})> _boundaries = Queue();

  int _frameCount = 0;
  int _startUs = 0;
  int _endUs = 0;
  final _DurationStats _build = _DurationStats();
  final _DurationStats _raster = _DurationStats();
  final _DurationStats _total = _DurationStats();
  int _worstTotalUs = -1;
  int _worstAtUs = 0;
  int _worstBuildUs = 0;
  int _worstRasterUs = 0;
  int _worstVsyncOverheadUs = 0;

  /// Starts recording for a session whose clock reads [atMs] now.
  void begin({required int atMs, String? route}) {
    _beganUs = nowUs();
    _originUs = _beganUs - atMs * 1000;
    _route = route;
    _boundaries.clear();
    _resetWindow();
    if (_active) return;
    _active = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  /// Frames whose build starts from now on belong to [route].
  void routeChanged(String? route) {
    if (_active) _boundaries.add((atUs: nowUs(), route: route));
  }

  /// Emits what was counted so far. Frames the engine has not reported yet
  /// count towards the next window, or are lost when recording stops.
  void flush(TugboatFrameWindowReason reason) {
    if (!_active) return;
    while (_boundaries.isNotEmpty) {
      _crossBoundary();
    }
    _emitWindow(reason);
  }

  /// Emits the last window and stops recording.
  void end() {
    if (!_active) return;
    flush(TugboatFrameWindowReason.sessionEnd);
    stop();
  }

  /// Stops recording without emitting.
  void stop() {
    if (!_active) return;
    _active = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      if (!_active) return;
      _addFrame(timing);
    }
  }

  void _addFrame(FrameTiming timing) {
    final buildStartUs = timing.timestampInMicroseconds(FramePhase.buildStart);
    if (buildStartUs < _beganUs) return;
    while (_boundaries.isNotEmpty && buildStartUs >= _boundaries.first.atUs) {
      _crossBoundary();
    }
    if (_frameCount == 0) _startUs = buildStartUs;
    _frameCount++;
    _endUs = timing.timestampInMicroseconds(FramePhase.rasterFinish);
    final buildUs = timing.buildDuration.inMicroseconds;
    final rasterUs = timing.rasterDuration.inMicroseconds;
    final totalUs = timing.totalSpan.inMicroseconds;
    _build.add(buildUs);
    _raster.add(rasterUs);
    _total.add(totalUs);
    if (totalUs > _worstTotalUs) {
      _worstTotalUs = totalUs;
      _worstAtUs = buildStartUs;
      _worstBuildUs = buildUs;
      _worstRasterUs = rasterUs;
      _worstVsyncOverheadUs = timing.vsyncOverhead.inMicroseconds;
    }
  }

  void _crossBoundary() {
    _emitWindow(TugboatFrameWindowReason.routeChange);
    _route = _boundaries.removeFirst().route;
  }

  int _atMs(int frameClockUs) => (frameClockUs - _originUs) ~/ 1000;

  void _emitWindow(TugboatFrameWindowReason reason) {
    if (_frameCount == 0) return;
    final refreshRate = _refreshRateHz();
    final data = <String, Object?>{
      if (_route != null) 'route': _route,
      'reason': reason.wireName,
      'startAtMs': _atMs(_startUs),
      'endAtMs': _atMs(_endUs),
      'frameCount': _frameCount,
      if (refreshRate != null) 'refreshRateHz': refreshRate,
      'bucketBoundsUs': tugboatFrameBucketBoundsUs,
      'build': _build.toJson(),
      'raster': _raster.toJson(),
      'total': _total.toJson(),
      'worstFrame': {
        'atMs': _atMs(_worstAtUs),
        'buildUs': _worstBuildUs,
        'rasterUs': _worstRasterUs,
        'vsyncOverheadUs': _worstVsyncOverheadUs,
        'totalUs': _worstTotalUs,
      },
    };
    _resetWindow();
    emit(data);
  }

  void _resetWindow() {
    _frameCount = 0;
    _worstTotalUs = -1;
    _build.reset();
    _raster.reset();
    _total.reset();
  }

  static double? _refreshRateHz() {
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isEmpty) return null;
      final rate = views.first.display.refreshRate;
      return rate.isFinite && rate > 0 ? rate : null;
    } catch (_) {
      return null;
    }
  }
}
