// An app in a melos-style `packages/flutter_shop/lib/` (not Flutter's own).
import 'package:flutter/material.dart';

/// A one-button app, as a fixture app in this directory's `lib/`.
Widget buildShop(GlobalKey rootKey) => MaterialApp(
  home: RepaintBoundary(
    key: rootKey,
    child: Scaffold(
      body: Center(
        child: FilledButton(onPressed: () {}, child: const Text('Buy')),
      ),
    ),
  ),
);
