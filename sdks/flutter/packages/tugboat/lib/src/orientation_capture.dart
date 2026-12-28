import 'dart:async';

import 'package:flutter/widgets.dart';

/// Reports portrait/landscape flips of the app's view.
///
/// The orientation is the view's aspect, as in [MediaQueryData.orientation]:
/// wider than tall is landscape, anything else portrait. The keyboard does not
/// resize the view, so it never counts as a flip. A flip is reported once the
/// view has held the new orientation for [debounce] after its last metrics
/// change, so the intermediate sizes of a rotation or a window drag, and a flip
/// that is undone at once, report nothing.
class OrientationCapture {
  OrientationCapture({
    required this.readScreenSize,
    required this.nowMs,
    required this.onChange,
    this.debounce = const Duration(milliseconds: 300),
  });

  /// The view's size in logical pixels; null or empty when unknown.
  final Size? Function() readScreenSize;
  final int Function() nowMs;

  /// `changedAtMs` is when the flip was first seen, before the debounce.
  final void Function({
    required Orientation previous,
    required Orientation orientation,
    required Size screenSize,
    required int changedAtMs,
  })
  onChange;
  final Duration debounce;

  Orientation? _reported;
  int? _changedAtMs;
  Timer? _timer;
  bool _paused = false;

  void install() => _guard(() => _reported = _orientationOf(readScreenSize()));

  /// Call on every view metrics change. Starts a timer only while the view's
  /// orientation differs from the last reported one.
  void handleMetricsChange() {
    if (_paused) return;
    _guard(() {
      final current = _orientationOf(readScreenSize());
      if (current == null) return;
      _reported ??= current;
      if (current == _reported) {
        _cancel();
        return;
      }
      _changedAtMs ??= nowMs();
      _timer?.cancel();
      _timer = Timer(debounce, _settle);
    });
  }

  /// Ignores metrics while the app is in the background: iOS lays the app out
  /// in other orientations there to take its app-switcher snapshots.
  void pause() {
    _paused = true;
    _cancel();
  }

  /// Resumes and picks up a rotation made while the app was away.
  void resume() {
    _paused = false;
    handleMetricsChange();
  }

  void dispose() => pause();

  void _settle() {
    final changedAtMs = _changedAtMs;
    _cancel();
    _guard(() {
      final size = readScreenSize();
      final current = _orientationOf(size);
      final previous = _reported;
      if (size == null || current == null || current == previous) return;
      _reported = current;
      if (previous == null || changedAtMs == null) return;
      onChange(
        previous: previous,
        orientation: current,
        screenSize: size,
        changedAtMs: changedAtMs,
      );
    });
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _changedAtMs = null;
  }

  static Orientation? _orientationOf(Size? size) {
    if (size == null || size.isEmpty) return null;
    return size.width > size.height
        ? Orientation.landscape
        : Orientation.portrait;
  }

  /// Capture must never interrupt the host app.
  void _guard(void Function() body) {
    try {
      body();
    } catch (error) {
      debugPrint('[tugboat] orientation capture failed: $error');
    }
  }
}
