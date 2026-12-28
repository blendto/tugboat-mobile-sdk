import 'dart:async';
import 'dart:io';

/// Why a `memory_sample` was taken.
enum TugboatMemorySampleTrigger {
  sessionStart('session_start'),
  interval('interval'),
  routeChange('route_change'),
  appBackgrounded('app_backgrounded'),
  appForegrounded('app_foregrounded');

  const TugboatMemorySampleTrigger(this.wireName);

  final String wireName;
}

/// One reading of the app process's resident memory, in bytes.
typedef TugboatMemoryReading = ({int rssBytes, int maxRssBytes});

TugboatMemoryReading _readProcessMemory() =>
    (rssBytes: ProcessInfo.currentRss, maxRssBytes: ProcessInfo.maxRss);

/// Reads the process memory on a slow timer and when asked.
///
/// It only measures: what a trend means is decided downstream.
class MemorySampler {
  MemorySampler({
    required Duration interval,
    required this.onSample,
    this.read = _readProcessMemory,
  }) : interval = interval < minInterval ? minInterval : interval;

  /// Shorter configured intervals are raised to this.
  static const Duration minInterval = Duration(seconds: 5);

  final Duration interval;
  final TugboatMemoryReading Function() read;
  final void Function(
    TugboatMemorySampleTrigger trigger,
    TugboatMemoryReading reading,
  )
  onSample;

  Timer? _timer;

  /// Starts the timer, or restarts it from now.
  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(
      interval,
      (_) => sample(TugboatMemorySampleTrigger.interval),
    );
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void sample(TugboatMemorySampleTrigger trigger) {
    final TugboatMemoryReading reading;
    try {
      reading = read();
    } catch (_) {
      // The platform cannot report it: no sample, and the host app goes on.
      return;
    }
    onSample(trigger, reading);
  }
}
