part of 'anchors.dart';

/// Exploration builds only: the app's own `lib/` directory (absolute, with a
/// trailing slash), set by the build as
/// `--dart-define=TUGBOAT_CODE_ROOT=<path>/`. Empty (the default) records no
/// code chain, and the compiler drops everything behind it, so normal builds
/// never touch the widget inspector and their output does not change.
const String _tugboatCodeRoot = String.fromEnvironment('TUGBOAT_CODE_ROOT');

/// The most entries a code chain holds.
const int _maxCodeChain = 8;

/// Where each widget was created, as `file:line:column` (empty when unknown).
/// A widget instance is immutable, so one lookup serves every later frame.
final Expando<String> _creationLocations = Expando<String>('tugboatCreation');

/// The creation locations (from widget creation tracking, which `flutter run`
/// and `flutter test` turn on) of [element] and its ancestors that are in the
/// app's own `lib/`, nearest first, at most [_maxCodeChain], each as
/// `Type@<path under lib/>:line:column`. Evidence only: never hash input.
List<String> _tugboatCodeChain(Element element) {
  if (_tugboatCodeRoot.isEmpty) return const [];
  return _codeChainUnder(_tugboatCodeRoot, element);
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
/// when creation tracking is off or the widget has no location. Never throws:
/// capture must not interrupt the host app.
String? _readCreationLocation(Element element) {
  try {
    // ignore: invalid_use_of_visible_for_testing_member
    final props = InspectorSerializationDelegate(
      service: WidgetInspectorService.instance,
    ).additionalNodeProperties(element.toDiagnosticsNode());
    final location = props['creationLocation'];
    if (location is! Map) return null;
    final file = location['file'];
    if (file is! String) return null;
    var path = file;
    if (file.startsWith('file:')) path = Uri.parse(file).toFilePath();
    return '$path:${location['line']}:${location['column']}';
  } catch (_) {
    return null;
  }
}
