// Not in any package `lib/`: a `test/` below a `/lib/` that is only a parent
// directory, as when a checkout sits under `/var/lib/ci/`.
import 'package:flutter/material.dart';

/// A one-button app, as a fixture app in this directory's `lib/`.
Widget buildOutside(GlobalKey rootKey) => MaterialApp(
  home: RepaintBoundary(
    key: rootKey,
    child: Scaffold(
      body: Center(
        child: FilledButton(onPressed: () {}, child: const Text('Buy')),
      ),
    ),
  ),
);
