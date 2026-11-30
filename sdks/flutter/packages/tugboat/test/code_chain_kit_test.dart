// A missing chain is acceptable, a wrong one is not (BLE-761). With two
// candidate `lib/` directories (an app and an in-repo UI kit that creates more
// widgets than the app) detection must not pick one, and must not remember a
// pick from a kit-built splash. `TUGBOAT_CODE_ROOT` is how such an app chooses.
//
// Run twice: plainly (no chain) and with
// `--dart-define=TUGBOAT_CODE_ROOT=<this package>/test/code_chain_fixtures/kit_app/lib/`
// (the app's chain). tool/ci/run-flutter-tests.sh does both.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/anchors.dart';

// ignore_for_file: avoid_relative_lib_imports
import 'code_chain_fixtures/kit_app/lib/kit_app.dart';

const _overridden = String.fromEnvironment('TUGBOAT_CODE_ROOT') != '';

Future<List<String>> _tapChain(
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

  group('app plus in-repo UI kit', () {
    testWidgets('the kit does not outvote the app: no chain, or the app\'s own '
        'with the override', (tester) async {
      final key = GlobalKey();
      final chain = await _tapChain(tester, buildKitApp(key), key);
      if (_overridden) {
        // Only the app's widgets, relative to the app's lib/.
        expect(chain, isNotEmpty);
        expect(
          chain.every((e) => e.contains('@kit_app.dart:')),
          isTrue,
          reason: '$chain',
        );
        expect(chain.first, startsWith('KitButton@'));
      } else {
        expect(chain, isEmpty);
      }
    });

    testWidgets('a splash built by the kit is not remembered as the root', (
      tester,
    ) async {
      final splashKey = GlobalKey();
      final splash = await _tapChain(
        tester,
        buildKitSplashApp(splashKey),
        splashKey,
      );
      final homeKey = GlobalKey();
      final home = await _tapChain(tester, buildKitApp(homeKey), homeKey);
      if (_overridden) {
        expect(
          splash.every((e) => e.contains('@kit_app.dart:')),
          isTrue,
          reason: '$splash',
        );
        expect(home, isNotEmpty);
        expect(
          home.every((e) => e.contains('@kit_app.dart:')),
          isTrue,
          reason: '$home',
        );
      } else {
        expect(splash, isEmpty);
        expect(home, isEmpty);
      }
    });
  }, skip: !tracked);
}
