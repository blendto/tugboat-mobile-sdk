// `codeChain` is exploration-only evidence (BLE-761). It is recorded only when
// all three hold: the SDK is in exploration mode (`emitSceneInventory`),
// Flutter tracks widget creation (`flutter test` does) and the build passed
// `--dart-define=TUGBOAT_CODE_ROOT=<app lib/>`. The define is a build-time
// constant, so this file runs three times (tool/ci/run-flutter-tests.sh): plain
// (define missing), with the define set to `code_chain_app/lib` (the "app" in
// code_chain_app/lib/app.dart; no trailing slash, which is added) and with
// `--no-track-widget-creation`.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/anchors.dart';
import 'package:tugboat/tugboat.dart';

// ignore: avoid_relative_lib_imports
import 'code_chain_app/lib/app.dart';

const _defined = String.fromEnvironment('TUGBOAT_CODE_ROOT') != '';

// What the CI run is meant to exercise (`on`, `untracked`), so a run whose
// groups are all skipped fails instead of passing quietly.
const _expect = String.fromEnvironment('TUGBOAT_CODE_CHAIN_EXPECT');

const _explorationConfig = TugboatReplayConfig(
  enabled: true,
  emitSceneInventory: true,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  enableGlobalPointerCapture: false,
  capturePixelRatio: 1,
);

const _plainConfig = TugboatReplayConfig(
  enabled: true,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  enableGlobalPointerCapture: false,
  capturePixelRatio: 1,
);

Future<(AnchorResolver, Offset)> _pumpApp(
  WidgetTester tester, {
  required bool exploration,
  Widget? body,
  String text = 'Buy',
}) async {
  final rootKey = GlobalKey();
  await tester.pumpWidget(buildCodeChainApp(rootKey: rootKey, body: body));
  await tester.pumpAndSettle();
  return (
    AnchorResolver(rootKey: rootKey, recordCodeChain: exploration),
    tester.getCenter(find.text(text)),
  );
}

TugboatSceneInventory _inventory(
  AnchorResolver resolver, {
  bool withBoundsEvidence = false,
}) => resolver.buildSceneInventory(
  route: '/home',
  keyboardOpen: false,
  modalOpen: false,
  withBoundsEvidence: withBoundsEvidence,
)!;

void main() {
  // `flutter test` tracks widget creation unless run with
  // `--no-track-widget-creation`, which tool/ci/run-flutter-tests.sh also does.
  final tracked = WidgetInspectorService.instance.isWidgetCreationTracked();

  test('the CI run exercises what it is meant to', () {
    if (_expect == 'on') expect(tracked && _defined, isTrue);
    if (_expect == 'untracked') expect(tracked, isFalse);
  });

  group('code root helpers', () {
    test('a root gets a trailing slash; relative or `/` is rejected', () {
      expect(normalizeTugboatCodeRoot('/app/lib/'), '/app/lib/');
      expect(normalizeTugboatCodeRoot('/app/lib'), '/app/lib/');
      expect(normalizeTugboatCodeRoot(''), '');
      expect(normalizeTugboatCodeRoot('/'), '');
      expect(normalizeTugboatCodeRoot('app/lib/'), '');
      expect(normalizeTugboatCodeRoot('lib'), '');
    });

    test('a location is matched under the root only', () {
      const root = '/app/lib/';
      expect(
        codeLocationUnderTugboatRoot(root, '/app/lib/main.dart:3:5'),
        'main.dart:3:5',
      );
      expect(
        codeLocationUnderTugboatRoot(root, '/app/lib/ui/a.dart:1:2'),
        'ui/a.dart:1:2',
      );
      // `/app/lib` normalised does not match a sibling directory.
      expect(
        codeLocationUnderTugboatRoot(root, '/app/lib_other/x.dart:1:1'),
        isNull,
      );
      expect(codeLocationUnderTugboatRoot(root, '/other/x.dart:1:1'), isNull);
      expect(codeLocationUnderTugboatRoot(root, ''), isNull);
    });

    test('file URLs are percent-decoded; plain paths and junk are handled', () {
      expect(
        tugboatCreationLocationText('file:///my%20app/lib/a.dart', 3, 7),
        '/my app/lib/a.dart:3:7',
      );
      expect(
        tugboatCreationLocationText('/app/lib/a.dart', 1, 2),
        '/app/lib/a.dart:1:2',
      );
      expect(tugboatCreationLocationText(null, 1, 2), isNull);
      expect(tugboatCreationLocationText(42, 1, 2), isNull);
      // A decoded space matches a root that has one.
      expect(
        codeLocationUnderTugboatRoot(
          '/my app/lib/',
          tugboatCreationLocationText('file:///my%20app/lib/a.dart', 3, 7)!,
        ),
        'a.dart:3:7',
      );
    });
  });

  // Entries are relative to the code root, the app's `lib/`.
  final entryFormat = RegExp(r'^\w+@app\.dart:\d+:\d+$');

  void expectAppChain(List<String> chain) {
    expect(chain, isNotEmpty);
    for (final entry in chain) {
      expect(entry, matches(entryFormat), reason: entry);
    }
    // Nearest first: the button before the row that holds it.
    final button = chain.indexWhere((e) => e.startsWith('FilledButton@'));
    final row = chain.indexWhere((e) => e.startsWith('Row@'));
    expect(button, greaterThanOrEqualTo(0), reason: '$chain');
    expect(row, greaterThan(button), reason: '$chain');
  }

  group('outside exploration mode', () {
    testWidgets('tap target and inventory carry no codeChain', (tester) async {
      final (resolver, center) = await _pumpApp(tester, exploration: false);
      final lookups = debugTugboatCreationLookups;

      final target = resolver.targetAt(center, route: '/home');
      expect(target?.fingerprint, isNotEmpty);
      expect(target!.codeChain, isEmpty);
      expect(target.toJson().containsKey('codeChain'), isFalse);

      final inventory = _inventory(resolver);
      expect(inventory.elements, isNotEmpty);
      for (final entry in inventory.elements) {
        expect(entry.codeChain, isEmpty);
        expect(entry.toJson().containsKey('codeChain'), isFalse);
      }
      // The widget inspector was never asked for a location.
      expect(debugTugboatCreationLookups, lookups);
    });

    testWidgets('a plain replay config records no codeChain on a tap', (
      tester,
    ) async {
      final controller = await _mountController(tester, _plainConfig);
      final lookups = debugTugboatCreationLookups;
      final button = tester.getCenter(find.text('Buy'));
      controller.recordPointerDown(button);
      controller.recordPointerUp(button);
      await _finish(tester, controller);

      final tap = _lastInteraction(controller);
      expect(tap.targetAnchor, isNotNull);
      expect(tap.targetAnchor!.toJson().containsKey('codeChain'), isFalse);
      // Nothing asked the widget inspector for a location.
      expect(debugTugboatCreationLookups, lookups);
    });
  });

  group('exploration mode, tracking on, TUGBOAT_CODE_ROOT set', () {
    testWidgets('tap target carries an app-only, nearest-first chain', (
      tester,
    ) async {
      final (resolver, center) = await _pumpApp(tester, exploration: true);

      final target = resolver.targetAt(center, route: '/home');
      expectAppChain(target!.codeChain);
      expect(target.toJson()['codeChain'], target.codeChain);
    });

    testWidgets('inventory entry carries the chain', (tester) async {
      final (resolver, center) = await _pumpApp(tester, exploration: true);
      final inventory = _inventory(resolver);
      final target = resolver.targetAt(center, route: '/home')!;
      final entry = inventory.elements.firstWhere(
        (e) => e.fingerprint == target.fingerprint,
      );
      expectAppChain(entry.codeChain);
      expect(entry.toJson()['codeChain'], entry.codeChain);
      expect(entry.copyWith(tag: 'x').codeChain, entry.codeChain);
    });

    testWidgets('a control hidden under ExcludeSemantics carries a chain', (
      tester,
    ) async {
      final (resolver, _) = await _pumpApp(
        tester,
        exploration: true,
        body: hiddenButton(),
        text: 'Hidden',
      );
      final entry = _inventory(
        resolver,
        withBoundsEvidence: true,
      ).elements.firstWhere((e) => e.widgetType == 'FilledButton');
      // Like the context-graph patch, the chain is the hit target's: the
      // identity element the hidden control keeps, and its ancestors.
      expect(entry.codeChain, isNotEmpty);
      expect(entry.codeChain.first, startsWith('Center@'));
      expect(entry.toJson()['codeChain'], entry.codeChain);
    });

    testWidgets('the chain is capped at 8 entries, nearest first', (
      tester,
    ) async {
      final (resolver, center) = await _pumpApp(
        tester,
        exploration: true,
        body: nestedButton(12),
        text: 'Deep',
      );
      final target = resolver.targetAt(center, route: '/home')!;
      expect(target.codeChain, hasLength(8));
      expect(target.codeChain.first, startsWith('FilledButton@'));
      expect(
        target.codeChain.skip(1).every((e) => e.startsWith('Padding@')),
        isTrue,
        reason: '${target.codeChain}',
      );
    });

    testWidgets('a replay config in exploration mode records it on a tap', (
      tester,
    ) async {
      final controller = await _mountController(tester, _explorationConfig);
      final button = tester.getCenter(find.text('Buy'));
      controller.recordPointerDown(button);
      controller.recordPointerUp(button);
      await _finish(tester, controller);

      final tap = _lastInteraction(controller);
      expectAppChain(
        (tap.targetAnchor!.toJson()['codeChain'] as List).cast<String>(),
      );
    });

    testWidgets('inventory reuse: the hit target chain is kept only for the '
        'same control', (tester) async {
      final controller = await _mountController(tester, _explorationConfig);
      TugboatSceneInventoryEntry entry(String fingerprint) =>
          TugboatSceneInventoryEntry(
            fingerprint: fingerprint,
            canonicalPath: 'A/B',
            boundsNorm: const TugboatNormalizedBounds(
              left: 0,
              top: 0,
              width: 1,
              height: 1,
            ),
            tier: 'interactive',
            codeChain: const ['Entry@e.dart:1:1'],
          );
      const base = TugboatTargetAnchor(
        fingerprint: 'same',
        codeChain: ['Base@b.dart:2:2'],
      );

      expect(
        controller
            .debugTargetAnchorFromInventory(entry('same'), base: base)
            .codeChain,
        ['Base@b.dart:2:2'],
      );
      expect(
        controller
            .debugTargetAnchorFromInventory(entry('other'), base: base)
            .codeChain,
        isEmpty,
      );
    });

    testWidgets('identity does not change: the same JSON without codeChain', (
      tester,
    ) async {
      final rootKey = GlobalKey();
      await tester.pumpWidget(buildCodeChainApp(rootKey: rootKey));
      await tester.pumpAndSettle();
      final center = tester.getCenter(find.text('Buy'));
      final on = AnchorResolver(rootKey: rootKey, recordCodeChain: true);
      final off = AnchorResolver(rootKey: rootKey);

      Map<String, Object?> withoutChain(Map<String, Object?> json) =>
          {...json}..remove('codeChain');

      final onTarget = on.targetAt(center, route: '/home')!;
      final offTarget = off.targetAt(center, route: '/home')!;
      expect(onTarget.codeChain, isNotEmpty);
      expect(withoutChain(onTarget.toJson()), offTarget.toJson());
      expect(onTarget.fingerprint, offTarget.fingerprint);
      expect(onTarget.canonicalPath, offTarget.canonicalPath);

      final onInventory = _inventory(on);
      final offInventory = _inventory(off);
      expect(onInventory.inventoryHash, offInventory.inventoryHash);
      expect(
        [for (final e in onInventory.elements) withoutChain(e.toJson())],
        [for (final e in offInventory.elements) e.toJson()],
      );
      expect(onInventory.elements.any((e) => e.codeChain.isNotEmpty), isTrue);
    });
  }, skip: !tracked || !_defined);

  group('TUGBOAT_CODE_ROOT missing', () {
    testWidgets('exploration mode records no codeChain and never asks the '
        'inspector', (tester) async {
      final (resolver, center) = await _pumpApp(tester, exploration: true);
      final lookups = debugTugboatCreationLookups;

      final target = resolver.targetAt(center, route: '/home');
      expect(target?.fingerprint, isNotEmpty);
      expect(target!.toJson().containsKey('codeChain'), isFalse);
      for (final entry in _inventory(resolver).elements) {
        expect(entry.toJson().containsKey('codeChain'), isFalse);
      }
      expect(debugTugboatCreationLookups, lookups);
    });

    testWidgets('logs one line, once, with no path', (tester) async {
      final lines = <String>[];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => lines.add(message ?? '');
      debugResetTugboatCodeChainLog();

      final (resolver, center) = await _pumpApp(tester, exploration: true);
      try {
        resolver.targetAt(center, route: '/home');
        _inventory(resolver);
        resolver.targetAt(center, route: '/home');
      } finally {
        debugPrint = original;
      }

      final ours = lines.where((l) => l.contains('codeChain')).toList();
      expect(ours, hasLength(1));
      expect(ours.single, contains('TUGBOAT_CODE_ROOT'));
      // No path of this machine or checkout.
      expect(ours.single, isNot(contains(Directory.current.path)));
      expect(ours.single, isNot(contains('/Users/')));
    });
  }, skip: _defined || !tracked);

  group('widget creation not tracked (--no-track-widget-creation)', () {
    testWidgets('exploration mode records no codeChain and throws nothing', (
      tester,
    ) async {
      final (resolver, center) = await _pumpApp(tester, exploration: true);
      final before = debugTugboatCreationLookups;

      final target = resolver.targetAt(center, route: '/home');
      expect(target?.fingerprint, isNotEmpty);
      expect(target!.toJson().containsKey('codeChain'), isFalse);
      for (final entry in _inventory(resolver).elements) {
        expect(entry.toJson().containsKey('codeChain'), isFalse);
      }
      expect(debugTugboatCreationLookups, before);
    });
  }, skip: tracked);
}

Future<TugboatReplayController> _mountController(
  WidgetTester tester,
  TugboatReplayConfig config,
) async {
  TugboatReplay.debugConfigureControllerForTest = (controller) {
    controller.debugExecuteCapture =
        ({required trigger, required force}) async =>
            controller.debugSeedFrame(trigger: trigger);
  };
  addTearDown(TugboatReplay.resetForTest);
  await tester.pumpWidget(
    buildCodeChainApp(
      rootKey: GlobalKey(),
      builder: (context, child) =>
          TugboatReplay.wrapApp(config: config, child: child!),
    ),
  );
  await tester.pump();
  await tester.pump();
  final controller = TugboatReplay.controller;
  expect(controller?.session, isNotNull);
  return controller!;
}

Future<void> _finish(
  WidgetTester tester,
  TugboatReplayController controller,
) async {
  await tester.pump();
  await controller.drainPointerQueue();
  await tester.pump(const Duration(milliseconds: 350));
  await controller.drainPointerQueue();
}

TugboatEvent _lastInteraction(TugboatReplayController controller) => controller
    .session!
    .events
    .where((event) => event.type == 'interaction')
    .last;
