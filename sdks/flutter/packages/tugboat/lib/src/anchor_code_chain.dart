part of 'anchors.dart';

/// Optional override of the code root: the app's own `lib/` directory
/// (absolute, trailing slash), `--dart-define=TUGBOAT_CODE_ROOT=<path>/`.
/// Empty (the default) detects the root from the app's root widget instead.
const String _tugboatCodeRootOverride = String.fromEnvironment(
  'TUGBOAT_CODE_ROOT',
);

/// The most entries a code chain holds.
const int _maxCodeChain = 8;

/// How often a failed root detection is retried before giving up.
const int _maxRootDetections = 3;

/// Where each widget was created, as `path:line:column` (empty when unknown).
/// A widget instance is immutable, so one lookup serves every later frame.
final Expando<String> _creationLocations = Expando<String>('tugboatCreation');

String? _detectedCodeRoot;
int _rootDetections = 0;

/// Forgets the detected code root. For tests.
@visibleForTesting
void debugResetTugboatCodeRoot() {
  _detectedCodeRoot = null;
  _rootDetections = 0;
}

/// The code chain of [element] when [enabled] (exploration mode) and Flutter
/// tracks widget creation: the creation locations of [element] and its
/// ancestors that are in the app's own `lib/`, nearest first, at most
/// [_maxCodeChain], each as `Type@<path under lib/>:line:column`. Empty
/// otherwise, and then the widget inspector is never called. Evidence only:
/// never hash input.
List<String> _tugboatCodeChain(Element element, {required bool enabled}) {
  if (!enabled) return const [];
  try {
    // ignore: invalid_use_of_visible_for_testing_member
    if (!WidgetInspectorService.instance.isWidgetCreationTracked()) {
      return const [];
    }
    final root = _tugboatCodeRootOverride.isNotEmpty
        ? _tugboatCodeRootOverride
        : _appCodeRoot();
    if (root == null) return const [];
    return _codeChainUnder(root, element);
  } catch (_) {
    // Capture must never interrupt the host app.
    return const [];
  }
}

List<String> _codeChainUnder(String root, Element element) {
  final chain = <String>[];
  void add(Element e) {
    final raw = _creationLocationOf(e);
    final at = raw.isEmpty ? -1 : raw.indexOf(root);
    if (at < 0) return;
    chain.add('${e.widget.runtimeType}@${raw.substring(at + root.length)}');
  }

  add(element);
  element.visitAncestorElements((ancestor) {
    add(ancestor);
    return chain.length < _maxCodeChain;
  });
  return chain;
}

String _creationLocationOf(Element element) {
  final widget = element.widget;
  final known = _creationLocations[widget];
  if (known != null) return known;
  final location = _readCreationLocation(element) ?? '';
  _creationLocations[widget] = location;
  return location;
}

/// `<absolute path>:line:column` from the public widget inspector, or null
/// when the widget has no location.
String? _readCreationLocation(Element element) {
  // ignore: invalid_use_of_visible_for_testing_member
  final props = InspectorSerializationDelegate(
    service: WidgetInspectorService.instance,
  ).additionalNodeProperties(element.toDiagnosticsNode());
  final location = props['creationLocation'];
  if (location is! Map) return null;
  final file = location['file'];
  if (file is! String) return null;
  final path = file.startsWith('file:') ? Uri.parse(file).toFilePath() : file;
  return '$path:${location['line']}:${location['column']}';
}

/// The app's `lib/` (absolute, trailing slash), from where the app's own root
/// widget was created: the first widget below Flutter's root whose creation
/// location is not in Flutter, another package or this SDK. Detected once and
/// cached. Null (no chain, never a guess) when it cannot be told, such as a
/// root created outside a `lib/` directory.
String? _appCodeRoot() {
  final known = _detectedCodeRoot;
  if (known != null) return known;
  if (_rootDetections >= _maxRootDetections) return null;
  _rootDetections++;
  final rootElement = WidgetsBinding.instance.rootElement;
  if (rootElement == null) return null;
  final location = _firstAppLocation(rootElement);
  if (location == null) return null;
  final at = location.lastIndexOf('/lib/');
  if (at < 0) return null;
  return _detectedCodeRoot = location.substring(0, at + '/lib/'.length);
}

String? _firstAppLocation(Element element) {
  final raw = _creationLocationOf(element);
  if (raw.isNotEmpty && !_isFrameworkLocation(raw)) return raw;
  String? found;
  element.visitChildren((child) {
    found ??= _firstAppLocation(child);
  });
  return found;
}

/// Flutter's own packages, pub packages and this SDK's source.
bool _isFrameworkLocation(String path) =>
    path.contains('/packages/flutter/') ||
    path.contains('/packages/flutter_') ||
    path.contains('/.pub-cache/') ||
    path.contains('/hosted/pub.dev/') ||
    RegExp(r'/tugboat(-[\w.+-]+)?/lib/').hasMatch(path);
