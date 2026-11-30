// `codeChain` is exploration-only evidence, switched on by a build-time
// define, so this file has two halves. The "off" half runs in the normal test
// run. The "on" half needs
// `--dart-define=TUGBOAT_CODE_ROOT=<this package>/test/` and is skipped
// without it; `tool/ci/run-flutter-tests.sh` runs it that way.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/anchors.dart';

const _codeRoot = String.fromEnvironment('TUGBOAT_CODE_ROOT');
const _on = _codeRoot != '';

/// An app-code widget: its creation site is in this file.
class BuyRow extends StatelessWidget {
  const BuyRow({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [FilledButton(onPressed: () {}, child: const Text('Buy'))],
    );
  }
}

Future<(AnchorResolver, Offset)> _pumpApp(WidgetTester tester) async {
  final rootKey = GlobalKey();
  await tester.pumpWidget(
    MaterialApp(
      home: RepaintBoundary(
        key: rootKey,
        child: const Scaffold(body: Center(child: BuyRow())),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (AnchorResolver(rootKey: rootKey), tester.getCenter(find.text('Buy')));
}

void main() {
  group('code chain off (no TUGBOAT_CODE_ROOT)', () {
    testWidgets('tap target and inventory carry no codeChain', (tester) async {
      final (resolver, center) = await _pumpApp(tester);

      final target = resolver.targetAt(center, route: '/home');
      expect(target?.fingerprint, isNotEmpty);
      expect(target!.codeChain, isEmpty);
      expect(target.toJson().containsKey('codeChain'), isFalse);

      final inventory = resolver.buildSceneInventory(
        route: '/home',
        keyboardOpen: false,
        modalOpen: false,
      );
      expect(inventory!.elements, isNotEmpty);
      for (final entry in inventory.elements) {
        expect(entry.codeChain, isEmpty);
        expect(entry.toJson().containsKey('codeChain'), isFalse);
      }
    }, skip: _on);
  });

  group('code chain on (TUGBOAT_CODE_ROOT set)', () {
    final entryFormat = RegExp(r'^\w+@code_chain_test\.dart:\d+:\d+$');

    void expectAppChain(List<String> chain) {
      expect(chain, isNotEmpty);
      expect(chain.length, lessThanOrEqualTo(8));
      for (final entry in chain) {
        expect(entry, matches(entryFormat), reason: entry);
      }
      // Nearest first: the button before the app widget that builds it.
      final button = chain.indexWhere((e) => e.startsWith('FilledButton@'));
      final row = chain.indexWhere((e) => e.startsWith('Row@'));
      expect(button, greaterThanOrEqualTo(0), reason: '$chain');
      expect(row, greaterThan(button), reason: '$chain');
      // Framework frames (MaterialApp's own Scaffold internals, etc.) are out.
      expect(chain.any((e) => e.contains('/')), isFalse);
    }

    testWidgets('tap target carries an app-only, nearest-first chain', (
      tester,
    ) async {
      final (resolver, center) = await _pumpApp(tester);

      final target = resolver.targetAt(center, route: '/home');
      expectAppChain(target!.codeChain);
      expect(target.toJson()['codeChain'], target.codeChain);
    }, skip: !_on);

    testWidgets('inventory entry carries the chain', (tester) async {
      final (resolver, center) = await _pumpApp(tester);
      final inventory = resolver.buildSceneInventory(
        route: '/home',
        keyboardOpen: false,
        modalOpen: false,
      )!;
      final target = resolver.targetAt(center, route: '/home')!;
      final entry = inventory.elements.firstWhere(
        (e) => e.fingerprint == target.fingerprint,
      );
      expectAppChain(entry.codeChain);
      expect(entry.toJson()['codeChain'], entry.codeChain);
      // Evidence only: the chain is not an identity field.
      expect(
        entry.copyWith(tag: 'x').codeChain,
        entry.codeChain,
        reason: 'copyWith keeps the chain',
      );
    }, skip: !_on);
  });
}
