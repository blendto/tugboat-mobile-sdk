// `codeChain` is exploration-only evidence (BLE-761). It is recorded when the
// SDK is in exploration mode (`emitSceneInventory`) and Flutter tracks widget
// creation (`flutter test` does). The app's `lib/` is detected from the app's
// root widget, which here is built in `code_chain_app/lib/app.dart`.
//
// `--dart-define=TUGBOAT_CODE_ROOT=<path>/` overrides the detection. That is a
// build-time constant, so the override tests only run when the define is set
// (`tool/ci/run-flutter-tests.sh` does that) and the detection tests only run
// when it is not.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/anchors.dart';
import 'package:tugboat/tugboat.dart';

// ignore: avoid_relative_lib_imports
import 'code_chain_app/lib/app.dart';

const _override = String.fromEnvironment('TUGBOAT_CODE_ROOT');
const _overridden = _override != '';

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
  // The path of an entry under the code root: the file under `lib/` when the
  // root is detected, the path under the override otherwise.
  final fileInEntry = _overridden
      ? r'code_chain_app/lib/app\.dart'
      : r'app\.dart';
  final entryFormat = RegExp('^\\w+@$fileInEntry:\\d+:\\d+\$');

  setUp(debugResetTugboatCodeRoot);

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
    });

    testWidgets('a plain replay config records no codeChain on a tap', (
      tester,
    ) async {
      final controller = await _mountController(tester, _plainConfig);
      final button = tester.getCenter(find.text('Buy'));
      controller.recordPointerDown(button);
      controller.recordPointerUp(button);
      await _finish(tester, controller);

      final tap = _lastInteraction(controller);
      expect(tap.targetAnchor, isNotNull);
      expect(tap.targetAnchor!.toJson().containsKey('codeChain'), isFalse);
    });
  });

  group('exploration mode', () {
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
  });

  group('code root detection', () {
    testWidgets('the root is the lib/ of the app root widget', (tester) async {
      final (resolver, center) = await _pumpApp(tester, exploration: true);
      final chain = resolver.targetAt(center, route: '/home')!.codeChain;
      // A path under the test's own file (not under code_chain_app/lib/) would
      // be left out, so a chain at all means the root was found.
      expect(chain, isNotEmpty);
      expect(chain.every((e) => e.contains('@app.dart:')), isTrue);
    }, skip: _overridden);

    testWidgets('no root, no chain (a root widget outside any lib/)', (
      tester,
    ) async {
      final rootKey = GlobalKey();
      // Built in this file, which is under test/, not lib/.
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: rootKey,
            child: Scaffold(
              body: Center(
                child: FilledButton(onPressed: () {}, child: const Text('Go')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final resolver = AnchorResolver(rootKey: rootKey, recordCodeChain: true);
      final target = resolver.targetAt(
        tester.getCenter(find.text('Go')),
        route: '/home',
      )!;
      expect(target.codeChain, isEmpty);
      expect(
        _inventory(resolver).elements.every((e) => e.codeChain.isEmpty),
        isTrue,
      );
    }, skip: _overridden);
  });

  group('TUGBOAT_CODE_ROOT override', () {
    testWidgets('wins over detection and sets the path root', (tester) async {
      // The override is `<package>/test/`, so entries start at
      // `code_chain_app/lib/app.dart`. Detection would have given `app.dart`.
      final (resolver, center) = await _pumpApp(tester, exploration: true);
      final chain = resolver.targetAt(center, route: '/home')!.codeChain;
      expectAppChain(chain);
      expect(chain.first, contains('@code_chain_app/lib/app.dart:'));
    }, skip: !_overridden);
  });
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
