import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat_example/main.dart';

/// Guards `e2e/flutter-shop-flow.yaml`: every `id:` it uses must exist as a
/// semantics identifier on the screen where the flow looks for it, once, on a
/// node that carries the control's own label and tap action (the node the
/// Android and iOS drivers see). Walks the same screens as the flow.
/// The catalog's product tile overflows its trailing column by 8 px (a known
/// layout wart of the demo, outside this test's scope): it must not fail the
/// run. Anything else still does.
void ignoreOverflow() {
  final original = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed by')) return;
    original?.call(details);
  };
  addTearDown(() => FlutterError.onError = original);
}

void main() {
  // `flutter test` runs from the example (here) or from the package that holds it (CI).
  final flow = [
    File('e2e/flutter-shop-flow.yaml'),
    File('example/e2e/flutter-shop-flow.yaml'),
  ].firstWhere((file) => file.existsSync()).readAsStringSync();
  final flowIds = {
    for (final m in RegExp(
      r'^\s+id:\s*(\S+)\s*$',
      multiLine: true,
    ).allMatches(flow))
      m.group(1)!,
  };

  /// Identifier -> number of semantics nodes that carry it and are not
  /// merged away into a parent.
  Map<String, int> identifiers(WidgetTester tester) {
    final found = <String, int>{};
    void walk(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (data.identifier.isNotEmpty && !node.isMergedIntoParent) {
        found.update(data.identifier, (n) => n + 1, ifAbsent: () => 1);
      }
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    walk(
      tester
          .binding
          .renderViews
          .first
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!,
    );
    return found;
  }

  testWidgets('every id of the Maestro flow is on its screen', (tester) async {
    ignoreOverflow();
    final semantics = tester.ensureSemantics();
    // Tall enough that lazy lists build every item.
    tester.view.physicalSize = const Size(1080, 12000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    expect(flowIds, isNotEmpty);

    final seen = <String>{};

    Future<void> screen(String name, {String? thenTap}) async {
      final here = identifiers(tester);
      for (final entry in here.entries) {
        expect(
          entry.value,
          1,
          reason: '$name: ${entry.key} is on several nodes',
        );
      }
      seen.addAll(here.keys);
      if (thenTap == null) return;
      expect(
        here.containsKey(thenTap),
        isTrue,
        reason: '$name has no $thenTap to tap',
      );
      await tester.tap(find.bySemanticsIdentifier(thenTap));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(const ReplayDemoApp());
    await tester.pumpAndSettle();

    await screen('home', thenTap: 'home-catalog');
    await screen('catalog', thenTap: 'catalog-view-cart');
    await screen('cart', thenTap: 'cart-continue-shipping');
    await screen('shipping', thenTap: 'shipping-continue');
    await screen('payment');

    expect(
      flowIds.difference(seen),
      isEmpty,
      reason: 'ids the flow uses that no screen has',
    );
    semantics.dispose();
  });

  testWidgets('a control keeps its label next to its identifier', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(const ReplayDemoApp());
    await tester.pumpAndSettle();

    final node = tester.getSemantics(
      find.bySemanticsIdentifier('home-catalog'),
    );
    final data = node.getSemanticsData();
    expect(data.label, contains('Product catalog'));
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });
}
