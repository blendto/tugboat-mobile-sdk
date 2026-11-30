part of 'anchors.dart';

/// Optional override of the code root: the app's own `lib/` directory
/// (absolute, trailing slash), `--dart-define=TUGBOAT_CODE_ROOT=<path>/`.
/// Empty (the default) detects the root from the app's widgets instead. Use it
/// for layouts the detection cannot settle (it records no chain rather than
/// guess).
const String _tugboatCodeRootOverride = String.fromEnvironment(
  'TUGBOAT_CODE_ROOT',
);

/// The most entries a code chain holds.
const int _maxCodeChain = 8;

/// How many elements root detection looks at, shallowest first.
const int _maxDetectionSample = 300;

/// The fewest widgets a `lib/` needs before it is taken as the app's: a tree
/// that only has a bootstrap wrapper so far must not settle the root.
const int _minRootVotes = 3;

/// Where each widget was created, as `path:line:column` (empty when unknown).
/// A widget instance is immutable, so one lookup serves every later frame.
final Expando<String> _creationLocations = Expando<String>('tugboatCreation');

String? _detectedCodeRoot;
bool _loggedAmbiguousRoot = false;

/// How many times the widget inspector was asked for a creation location. For
/// tests: it must not move outside exploration mode.
@visibleForTesting
int debugTugboatCreationLookups = 0;

/// Forgets the detected code root. For tests.
@visibleForTesting
void debugResetTugboatCodeRoot() {
  _detectedCodeRoot = null;
  _loggedAmbiguousRoot = false;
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
  final location = _readCreationLocation(widget.toDiagnosticsNode()) ?? '';
  _creationLocations[widget] = location;
  return location;
}

/// `<absolute path>:line:column` from the public widget inspector, or null
/// when the widget has no location.
String? _readCreationLocation(DiagnosticsNode node) {
  debugTugboatCreationLookups++;
  final props = InspectorSerializationDelegate(
    service: WidgetInspectorService.instance,
  ).additionalNodeProperties(node);
  final location = props['creationLocation'];
  if (location is! Map) return null;
  final file = location['file'];
  if (file is! String) return null;
  final path = file.startsWith('file:') ? Uri.parse(file).toFilePath() : file;
  return '$path:${location['line']}:${location['column']}';
}

/// The path of the file at [location] (`path:line:column`).
String _fileOf(String location) {
  final column = location.lastIndexOf(':');
  final line = column < 0 ? -1 : location.lastIndexOf(':', column - 1);
  return line < 0 ? location : location.substring(0, line);
}

/// Where the Flutter SDK's `packages/` directory is, from a widget Flutter
/// itself creates (the root of the tree). Null when it cannot be told.
String? _flutterPackagesDir(Element rootElement) {
  final file = _fileOf(_creationLocationOf(rootElement));
  const marker = '/packages/flutter/lib/';
  final at = file.indexOf(marker);
  return at < 0 ? null : file.substring(0, at + '/packages/'.length);
}

/// Where this SDK's own `lib/` is, from a widget this file creates.
String? _sdkLibDir() {
  final file = _fileOf(
    // ignore: prefer_const_constructors
    _readCreationLocation(SizedBox().toDiagnosticsNode()) ?? '',
  );
  final at = file.lastIndexOf('/lib/');
  return at < 0 ? null : file.substring(0, at + '/lib/'.length);
}

/// The directory segments a Dart package keeps outside its `lib/`. A file
/// under one of them after a `/lib/` is not in that `lib/` (a test under
/// `/var/lib/ci/`).
const _outsideLibSegments = {'test', 'integration_test', 'bin', 'tool'};

/// The `lib/` the file at [file] belongs to (the nearest enclosing one,
/// absolute with a trailing slash), or null when it is not under a `lib/`.
String? _enclosingLib(String file) {
  final at = file.lastIndexOf('/lib/');
  if (at < 0) return null;
  final rest = file.substring(at + '/lib/'.length).split('/');
  if (rest.any(_outsideLibSegments.contains)) return null;
  return file.substring(0, at + '/lib/'.length);
}

/// The app's `lib/`, chosen by majority: among the widgets in the tree that
/// were created outside Flutter, pub packages and this SDK, the `lib/` most of
/// them were created in (so a bootstrap package that wraps the app with a few
/// widgets loses to the app). Detected once a clear winner exists and cached;
/// until then the next call tries again (the tree may not have the app yet).
/// Null, so no chain and never a guess, when there is no winner or a tie.
String? _appCodeRoot() {
  final known = _detectedCodeRoot;
  if (known != null) return known;
  final rootElement = WidgetsBinding.instance.rootElement;
  if (rootElement == null) return null;
  final flutterPackages = _flutterPackagesDir(rootElement);
  final sdkLib = _sdkLibDir();
  if (flutterPackages == null || sdkLib == null) return null;

  final votes = <String, int>{};
  var seen = 0;
  final queue = <Element>[rootElement];
  for (var i = 0; i < queue.length && seen < _maxDetectionSample; i++) {
    final element = queue[i];
    seen++;
    element.visitChildren(queue.add);
    final raw = _creationLocationOf(element);
    if (raw.isEmpty) continue;
    final file = _fileOf(raw);
    if (file.startsWith(flutterPackages) ||
        file.startsWith(sdkLib) ||
        file.contains('/.pub-cache/') ||
        file.contains('/hosted/pub.dev/')) {
      continue;
    }
    final lib = _enclosingLib(file);
    if (lib != null) votes[lib] = (votes[lib] ?? 0) + 1;
  }
  if (votes.isEmpty) return null;
  final ranked = votes.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  if (ranked.first.value < _minRootVotes) return null;
  if (ranked.length > 1 && ranked[0].value == ranked[1].value) {
    if (!_loggedAmbiguousRoot) {
      _loggedAmbiguousRoot = true;
      debugPrint(
        'Tugboat: no codeChain, the app lib/ is ambiguous '
        '(${ranked[0].key} and ${ranked[1].key}); set TUGBOAT_CODE_ROOT.',
      );
    }
    return null;
  }
  return _detectedCodeRoot = ranked.first.key;
}
