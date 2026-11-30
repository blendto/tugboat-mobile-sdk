part of 'anchors.dart';

/// The app's own `lib/` directory (absolute), passed by the exploration build
/// as `--dart-define=TUGBOAT_CODE_ROOT=<path>/`. Empty (the default) records no
/// code chain.
const String _tugboatCodeRootDefine = String.fromEnvironment(
  'TUGBOAT_CODE_ROOT',
);

/// [_tugboatCodeRootDefine] with a trailing slash (so `/app/lib` does not also
/// match `/app/lib_other/`).
final String _tugboatCodeRoot =
    _tugboatCodeRootDefine.isEmpty || _tugboatCodeRootDefine.endsWith('/')
    ? _tugboatCodeRootDefine
    : '$_tugboatCodeRootDefine/';

/// The most entries a code chain holds.
const int _maxCodeChain = 8;

/// Where each widget was created, as `path:line:column` (empty when unknown).
/// A widget instance is immutable, so one lookup serves every later frame.
final Expando<String> _creationLocations = Expando<String>('tugboatCreation');

bool _loggedMissingRoot = false;

/// How many times the widget inspector was asked for a creation location. For
/// tests: it must not move unless a chain is being recorded.
@visibleForTesting
int debugTugboatCreationLookups = 0;

/// The code chain of [element], recorded only when all three hold: [enabled]
/// (exploration mode), Flutter tracks widget creation, and the build set
/// `TUGBOAT_CODE_ROOT`. Otherwise it is empty and the widget inspector is
/// never called. The chain is the creation locations of [element] and its
/// ancestors that are under the code root, nearest first, at most
/// [_maxCodeChain], each as `Type@<path under lib/>:line:column`. Evidence
/// only: never hash input.
List<String> _tugboatCodeChain(Element element, {required bool enabled}) {
  if (!enabled) return const [];
  try {
    if (!WidgetInspectorService.instance.isWidgetCreationTracked()) {
      return const [];
    }
    if (_tugboatCodeRoot.isEmpty) {
      _logMissingRoot();
      return const [];
    }
    return _codeChainUnder(_tugboatCodeRoot, element);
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

/// Once per process: exploration mode and tracking are on, but the build did
/// not pass the code root. `debugPrint` prints in profile builds too, which is
/// where exploration builds run.
void _logMissingRoot() {
  if (_loggedMissingRoot) return;
  _loggedMissingRoot = true;
  debugPrint(
    'Tugboat: no codeChain recorded: code chains need '
    "--dart-define=TUGBOAT_CODE_ROOT=<absolute path to the app's lib/>/.",
  );
}
