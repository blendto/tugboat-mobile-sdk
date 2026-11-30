// How the app's `lib/` is detected for `codeChain` (BLE-761): by majority of
// the widgets the app created, never locked onto a bootstrap package, a
// look-alike directory name, or a `/lib/` that is only a parent directory.
// The fixtures live under test/code_chain_fixtures/. A `TUGBOAT_CODE_ROOT`
// override replaces detection, so this file only runs without it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/anchors.dart';

// ignore_for_file: avoid_relative_lib_imports
import 'code_chain_app/lib/app.dart';
import 'code_chain_fixtures/core_pkg/lib/boot.dart';
import 'code_chain_fixtures/lib_parent/lib/work/test/outside.dart';
import 'code_chain_fixtures/packages/flutter_shop/lib/shop.dart';
import 'code_chain_fixtures/tugboat-demo/lib/demo.dart';

const _overridden = String.fromEnvironment('TUGBOAT_CODE_ROOT') != '';

/// Pumps [app] and returns the code chain of the tap target on 'Buy' in
/// exploration mode.
Future<List<String>> _chainOf(
  WidgetTester tester,
  Widget app,
  GlobalKey key,
) async {
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
  final resolver = AnchorResolver(rootKey: key, recordCodeChain: true);
  final target = resolver.targetAt(
    tester.getCenter(find.text('Buy')),
    route: '/home',
  );
  return target!.codeChain;
}

void main() {
  final tracked = WidgetInspectorService.instance.isWidgetCreationTracked();
  setUp(debugResetTugboatCodeRoot);

  group('code root detection', () {
    testWidgets('the root is the lib/ of the app', (tester) async {
      final key = GlobalKey();
      final chain = await _chainOf(
        tester,
        buildCodeChainApp(rootKey: key),
        key,
      );
      expect(chain, isNotEmpty);
      expect(chain.every((e) => e.contains('@app.dart:')), isTrue);
    });

    testWidgets('a bootstrap package around the app does not become the root', (
      tester,
    ) async {
      final key = GlobalKey();
      final chain = await _chainOf(
        tester,
        bootstrap(buildCodeChainApp(rootKey: key)),
        key,
      );
      // The app's widgets, not the bootstrap's (`boot.dart` is dropped).
      expect(chain, isNotEmpty);
      expect(
        chain.every((e) => e.contains('@app.dart:')),
        isTrue,
        reason: '$chain',
      );
    });

    testWidgets('an app under packages/flutter_shop/lib/ is not Flutter', (
      tester,
    ) async {
      final key = GlobalKey();
      final chain = await _chainOf(tester, buildShop(key), key);
      expect(chain.first, startsWith('FilledButton@shop.dart:'));
    });

    testWidgets('an app under tugboat-demo/lib/ is not this SDK', (
      tester,
    ) async {
      final key = GlobalKey();
      final chain = await _chainOf(tester, buildDemo(key), key);
      expect(chain.first, startsWith('FilledButton@demo.dart:'));
    });

    testWidgets('a file outside any lib/ below a /lib/ parent: no chain', (
      tester,
    ) async {
      final key = GlobalKey();
      expect(await _chainOf(tester, buildOutside(key), key), isEmpty);
    });

    testWidgets('a tree without app code yet records nothing, then settles '
        'once the app is there', (tester) async {
      // Several early inventories before an app widget exists.
      final early = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: early,
            child: const Scaffold(
              body: Center(
                child: FilledButton(onPressed: null, child: Text('Buy')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final earlyResolver = AnchorResolver(
        rootKey: early,
        recordCodeChain: true,
      );
      for (var i = 0; i < 6; i++) {
        final target = earlyResolver.targetAt(
          tester.getCenter(find.text('Buy')),
          route: '/home',
        );
        expect(target?.codeChain ?? const <String>[], isEmpty);
      }
      expect(
        earlyResolver
            .buildSceneInventory(
              route: '/home',
              keyboardOpen: false,
              modalOpen: false,
            )!
            .elements
            .every((e) => e.codeChain.isEmpty),
        isTrue,
      );

      // The app arrives: detection was not used up.
      final key = GlobalKey();
      final chain = await _chainOf(
        tester,
        buildCodeChainApp(rootKey: key),
        key,
      );
      expect(chain, isNotEmpty);
    });
  }, skip: _overridden || !tracked);
}
