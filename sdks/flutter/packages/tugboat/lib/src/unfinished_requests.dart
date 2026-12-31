import 'dart:convert';

/// What an `unfinished_requests` event was recorded at.
enum TugboatUnfinishedRequestsReason {
  routeChange('route_change'),
  appBackgrounded('app_backgrounded'),
  sessionEnd('session_end');

  const TugboatUnfinishedRequestsReason(this.wireName);

  final String wireName;
}

/// One started network call. Its `TugboatNetworkCall` token owns it.
class TugboatUnfinishedRequest {
  TugboatUnfinishedRequest._({
    required this.method,
    required this.route,
    required this.startedAtMs,
    required this.startedOnScreen,
  });

  final String method;

  /// The same value the call's `network_call` carries.
  final String route;
  final int startedAtMs;

  /// The visible route when the call started, null when unknown.
  final String? startedOnScreen;

  bool _finished = false;

  void finish() => _finished = true;
}

/// Keeps the session's network calls that have started and not finished.
class TugboatUnfinishedRequests {
  /// Calls listed in one event, the longest in flight first.
  static const int maxListed = 20;

  /// UTF-8 bytes of JSON one event's list can take.
  static const int maxListBytes = 8 * 1024;

  /// Calls remembered at once. Past it the oldest is forgotten.
  static const int maxTracked = 256;

  static const int _maxInFlightMs = 24 * 60 * 60 * 1000;

  // Weak, because an adapter can lose a call it never finishes: a Dio
  // interceptor that answers a 401 with a request of its own drops the first
  // one. A call the transport still works on keeps its token alive.
  final List<WeakReference<TugboatUnfinishedRequest>> _started = [];

  TugboatUnfinishedRequest start({
    required String method,
    required String route,
    required int startedAtMs,
    String? startedOnScreen,
  }) {
    if (_started.length >= maxTracked) {
      _forgetSettled();
      if (_started.length >= maxTracked) _started.removeAt(0);
    }
    final request = TugboatUnfinishedRequest._(
      method: method,
      route: route,
      startedAtMs: startedAtMs,
      startedOnScreen: startedOnScreen,
    );
    _started.add(WeakReference(request));
    return request;
  }

  void clear() => _started.clear();

  /// The `data` of one `unfinished_requests` event, or null when no call is in
  /// flight. [screen] is the route visible until now.
  Map<String, Object?>? snapshot({
    required TugboatUnfinishedRequestsReason reason,
    required int nowMs,
    String? screen,
  }) {
    _forgetSettled();
    var count = 0;
    var bytes = 0;
    var full = false;
    final listed = <Map<String, Object?>>[];
    for (final reference in _started) {
      final request = reference.target;
      if (request == null) continue;
      count++;
      if (full) continue;
      final entry = <String, Object?>{
        'method': request.method,
        'route': request.route,
        'inFlightMs': (nowMs - request.startedAtMs).clamp(0, _maxInFlightMs),
        if (request.startedOnScreen != null)
          'startedOnScreen': request.startedOnScreen,
      };
      bytes += utf8.encode(jsonEncode(entry)).length;
      full = listed.length == maxListed || bytes > maxListBytes;
      if (!full) listed.add(entry);
    }
    if (count == 0) return null;
    return {
      'reason': reason.wireName,
      if (screen != null) 'screen': screen,
      'inFlightCount': count,
      'requests': listed,
    };
  }

  void _forgetSettled() =>
      _started.removeWhere((reference) => reference.target?._finished ?? true);
}
