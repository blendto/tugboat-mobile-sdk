import 'package:flutter/material.dart';
import 'package:tugboat/tugboat.dart';

/// Support for the scripted end-to-end run (`e2e/flutter-shop-flow.yaml`,
/// `tool/ci/run-flutter-e2e.sh`).

/// Collector base URL for scripted runs, from
/// `--dart-define=TUGBOAT_COLLECTOR_URL=http://localhost:3000`.
///
/// Empty (the default) leaves the example without a collector, as before.
const String e2eCollectorUrl = String.fromEnvironment('TUGBOAT_COLLECTOR_URL');

/// The collector configuration for a scripted run, or null when
/// [e2eCollectorUrl] is not set.
///
/// Built from the real host (device, app and locale metadata) like a
/// production app would, so the run checks what the SDK really sends. The
/// API key is a placeholder: the local capture collector
/// (`tool/dev/capture-collector`) does not check it.
Future<TugboatCollectorConfig?> loadE2eCollector() async {
  if (e2eCollectorUrl.isEmpty) return null;
  return TugboatCollectorHost.fromPlatform(
    apiKey: 'e2e-local-key',
    baseUrl: e2eCollectorUrl,
    productionProfile: false,
  );
}

/// Names a control for UI automation (Maestro `id:`).
///
/// Flutter has no `testID`: the identifier is published as the Android
/// resource-id and the iOS `accessibilityIdentifier` through a [Semantics]
/// node. [MergeSemantics] folds that node into the control's own node, so
/// the identifier sits on the same node as the label and the tap action. A
/// bare [Semantics] puts it on a label-less parent of a Material button, which
/// iOS does not expose as an element.
///
/// Wrap a single control, not a container. Without a screen reader or an
/// automation driver running, Flutter builds no semantics, so this costs
/// nothing in a normal run.
extension E2eId on Widget {
  Widget e2eId(String id) => MergeSemantics(
    child: Semantics(identifier: id, child: this),
  );
}
