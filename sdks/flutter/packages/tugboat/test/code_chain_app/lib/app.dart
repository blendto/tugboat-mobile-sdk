// A stand-in for an app's `lib/`: code_chain_test.dart builds its widgets from
// here, so their creation locations are under `.../code_chain_app/lib/`, as an
// app's would be.
import 'package:flutter/material.dart';

class BuyRow extends StatelessWidget {
  const BuyRow({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [FilledButton(onPressed: () {}, child: const Text('Buy'))],
    );
  }
}

/// The app's root widget (what an app passes to `runApp`).
Widget buildCodeChainApp({
  required GlobalKey rootKey,
  TransitionBuilder? builder,
  Widget? body,
}) => MaterialApp(
  builder: builder,
  home: RepaintBoundary(
    key: rootKey,
    child: Scaffold(body: Center(child: body ?? const BuyRow())),
  ),
);

/// A button under [levels] app-created ancestors (all from this file).
Widget nestedButton(int levels) {
  Widget child = FilledButton(onPressed: () {}, child: const Text('Deep'));
  for (var i = 0; i < levels; i++) {
    child = Padding(padding: const EdgeInsets.all(1), child: child);
  }
  return child;
}

/// A control whose own semantics are replaced by a labelled wrapper, the way
/// a host's button wrapper does it (`Semantics > ExcludeSemantics > button`).
Widget hiddenButton() => Semantics(
  button: true,
  enabled: true,
  label: 'Hidden',
  child: ExcludeSemantics(
    child: FilledButton(onPressed: () {}, child: const Text('Hidden')),
  ),
);
