import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_start.dart';

/// What `deep_link` evidence says about when a link reached the app.
enum TugboatLinkArrival {
  /// The link launched the app: it is the initial route, or the platform
  /// pushed it as the app drew its first frame (what iOS does).
  launch('launch'),

  /// The app was already running.
  running('running');

  const TugboatLinkArrival(this.wireName);

  final String wireName;
}

/// Stands in for a path segment that looks like an id.
const String tugboatLinkIdPlaceholder = ':id';

const int _maxSegments = 12;
const int _maxSegmentLength = 40;

/// The `data` of a `deep_link` event for [uri], or null when nothing is left
/// to record. Only the scheme, host and path are read: never the user info,
/// port, query or fragment.
Map<String, Object?>? tugboatDeepLinkData(Uri uri, TugboatLinkArrival arrival) {
  final scheme = uri.scheme;
  final isWeb = scheme == 'http' || scheme == 'https';
  // `myapp://1234/edit`: what follows a custom scheme is often a path segment.
  final host = isWeb || uri.host.isEmpty ? uri.host : _maskSegment(uri.host);
  final path = _maskPath(uri);
  if (scheme.isEmpty && host.isEmpty && path.isEmpty) return null;
  return {
    'arrival': arrival.wireName,
    if (scheme.isNotEmpty) 'scheme': scheme,
    if (host.isNotEmpty) 'host': host,
    if (path.isNotEmpty) 'path': path,
  };
}

String _maskPath(Uri uri) {
  if (uri.path.isEmpty) return '';
  // Split before decoding, so an encoded slash stays inside its segment. An
  // encoded segment holds a `%`, which no plain word does.
  final segments = uri.path.split('/').where((s) => s.isNotEmpty).toList();
  final masked = segments.take(_maxSegments).map(_maskSegment).join('/');
  final prefix = uri.path.startsWith('/') ? '/' : '';
  final suffix = segments.length > _maxSegments ? '/…' : '';
  return '$prefix$masked$suffix';
}

/// Keeps a segment only when it reads as words the app's authors chose.
/// Everything else is masked: a lost word is better than a leaked id.
String _maskSegment(String segment) {
  if (_version.hasMatch(segment)) return segment;
  final isWords =
      segment.length <= _maxSegmentLength &&
      _words.hasMatch(segment) &&
      !_hex.hasMatch(segment);
  return isWords ? segment : tugboatLinkIdPlaceholder;
}

final _version = RegExp(r'^v\d{1,2}$');
final _hex = RegExp(r'^[a-fA-F]{8,}$');

/// Letters only, as `lower`, `Capitalized` or `camelCase` words of up to 20
/// letters, joined by `-`, `_` or `.`. Codes such as `KJHGFD` or `aBcDeF` do
/// not match.
final _words = RegExp(
  r'^(?:[a-z]{1,20}|[A-Z][a-z]{1,19})(?:[A-Z][a-z]{2,19})*'
  r'(?:[-_.](?:[a-z]{1,20}|[A-Z][a-z]{1,19})(?:[A-Z][a-z]{2,19})*)*$',
);

/// Reports routes and links the platform sends, without ever claiming one.
///
/// Like `SystemBackObserver`, it must register before the app's `WidgetsApp`
/// mounts: [WidgetsBinding] stops at the first observer that handles a link,
/// and `WidgetsApp` handles all of them. Being first also puts the link before
/// the navigation it causes.
class DeepLinkObserver with WidgetsBindingObserver {
  DeepLinkObserver({required this.onLink});

  /// Receives the `data` of one `deep_link` event.
  final void Function(TugboatLinkArrival arrival, Map<String, Object?> data)
  onLink;

  bool _registered = false;

  /// Registers with [WidgetsBinding] once. Safe to call before the binding
  /// exists; it then does nothing and a later call registers instead.
  void ensureRegistered() {
    if (_registered) return;
    final WidgetsBinding binding;
    try {
      binding = WidgetsBinding.instance;
    } catch (_) {
      return;
    }
    binding.addObserver(this);
    _registered = true;
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    try {
      // iOS holds a launch link back until the first frame is out and then
      // pushes it like any other.
      final arrival =
          TugboatColdStartTracker.instance.firstFrameWithin(_launchWindow)
          ? TugboatLinkArrival.launch
          : TugboatLinkArrival.running;
      final data = tugboatDeepLinkData(routeInformation.uri, arrival);
      if (data != null) onLink(arrival, data);
    } catch (error, stackTrace) {
      debugPrint('[tugboat] deep link capture failed: $error\n$stackTrace');
    }
    return SynchronousFuture<bool>(false);
  }

  static const Duration _launchWindow = Duration(seconds: 2);
}

/// The links that launched this process, kept for its first session: they
/// arrive before capture has started.
class TugboatLaunchLinks {
  TugboatLaunchLinks._();

  static TugboatLaunchLinks instance = TugboatLaunchLinks._();

  /// Stands in for the platform's initial route in a test.
  @visibleForTesting
  static String? debugInitialRoute;

  /// Test/helper: forgets this process's launch.
  static void resetForTest() {
    instance = TugboatLaunchLinks._();
    debugInitialRoute = null;
  }

  Map<String, Object?>? _pushed;
  bool _taken = false;

  /// Keeps the data of a launch link that was pushed before the first session.
  void hold(Map<String, Object?> data) {
    if (!_taken) _pushed = data;
  }

  /// The `data` of each launch link, once per process.
  List<Map<String, Object?>> take() {
    if (_taken) return const [];
    _taken = true;
    final pushed = _pushed;
    _pushed = null;
    return [?_initialRoute(), ?pushed];
  }

  static Map<String, Object?>? _initialRoute() {
    final route =
        debugInitialRoute ?? PlatformDispatcher.instance.defaultRouteName;
    // The platform's word for "no route was asked for".
    if (route == Navigator.defaultRouteName) return null;
    final uri = Uri.tryParse(route);
    return uri == null
        ? null
        : tugboatDeepLinkData(uri, TugboatLinkArrival.launch);
  }
}
