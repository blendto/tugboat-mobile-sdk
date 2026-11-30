// An app whose directory name looks like this SDK's (`tugboat-demo/lib/`).
import 'package:flutter/material.dart';

/// A one-button app, as a fixture app in this directory's `lib/`.
Widget buildDemo(GlobalKey rootKey) => MaterialApp(
  home: RepaintBoundary(
    key: rootKey,
    child: Scaffold(
      body: Center(
        child: FilledButton(onPressed: () {}, child: const Text('Buy')),
      ),
    ),
  ),
);
