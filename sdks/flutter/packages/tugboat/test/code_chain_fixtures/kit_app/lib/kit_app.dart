// An app that uses the in-repo UI kit in ../../ui_kit/lib/kit.dart.
import 'package:flutter/material.dart';

// ignore: avoid_relative_lib_imports
import '../../ui_kit/lib/kit.dart';

/// The app's home page: a kit button on a page of the app's own.
Widget buildKitApp(GlobalKey rootKey) => MaterialApp(
  home: RepaintBoundary(
    key: rootKey,
    child: Scaffold(
      body: Center(child: KitButton(label: 'Buy')),
    ),
  ),
);

/// A splash screen the kit builds, before the app's own home page.
Widget buildKitSplashApp(GlobalKey rootKey) => MaterialApp(
  home: RepaintBoundary(key: rootKey, child: KitSplash()),
);
