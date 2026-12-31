import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/text_shortening_capture.dart';
import 'package:tugboat/tugboat.dart';

import 'helpers/widget_capture_wait.dart';

const _config = TugboatReplayConfig(
  enabled: true,
  captureTextShortening: true,
  screenshotMaskLevel: TugboatScreenshotMaskLevel.explicitOnly,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  capturePixelRatio: 1.0,
);

final _controller = TextEditingController();

Future<void> _pumpField(
  WidgetTester tester, {
  TugboatReplayConfig config = _config,
  Widget? field,
}) async {
  TugboatReplay.debugConfigureControllerForTest = (controller) {
    controller.debugExecuteCapture =
        ({required trigger, required force}) async =>
            controller.debugSeedFrame(trigger: trigger);
  };
  addTearDown(TugboatReplay.resetForTest);
  _controller.clear();
  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [TugboatReplay.navigatorObserver],
      builder: (context, child) =>
          TugboatReplay.wrapApp(config: config, child: child!),
      home: Scaffold(
        body: Column(
          children: [
            field ?? TextField(controller: _controller),
            TextButton(
              onPressed: _controller.clear,
              child: const Text('Clear'),
            ),
          ],
        ),
      ),
    ),
  );
  await waitForTugboatCaptureWork(tester);
}

List<TugboatEvent> _events(String type) => TugboatReplay
    .controller!
    .session!
    .events
    .where((event) => event.type == type)
    .toList();

List<(Object?, Object?)> _lengths() => [
  for (final event in _events('text_field_shortened'))
    (event.data['lengthBefore'], event.data['lengthAfter']),
];

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
}

void main() {
  test('what counts as shortened', () {
    expect(tugboatIsTextShortening(1, 0), isTrue);
    expect(tugboatIsTextShortening(10, 5), isTrue);
    expect(tugboatIsTextShortening(10, 6), isFalse);
    expect(tugboatIsTextShortening(2, 1), isFalse);
    expect(tugboatIsTextShortening(0, 0), isFalse);
    expect(tugboatIsTextShortening(3, 8), isFalse);
  });

  testWidgets('records clears and large cuts with lengths, never the text', (
    tester,
  ) async {
    await _pumpField(tester);
    await _type(tester, 'blue running shoes');
    await _type(tester, 'blue running shoe');
    expect(_lengths(), isEmpty);
    await _type(tester, 'blue');
    await _type(tester, '');

    expect(_lengths(), [(17, 4), (4, 0)]);
    final event = _events('text_field_shortened').first;
    expect(event.stream, TugboatEventStream.evidence);
    expect(event.data.keys, {'lengthBefore', 'lengthAfter', 'route'});
    expect(event.data['route'], TugboatReplay.controller!.currentRoute);
    final json = jsonEncode(TugboatReplay.controller!.session!.toJson());
    expect(json, isNot(contains('blue')));
  });

  for (final (name, field) in <(String, Widget)>[
    ('TextField', TextField(controller: _controller)),
    ('TextFormField', TextFormField(controller: _controller)),
    ('CupertinoTextField', CupertinoTextField(controller: _controller)),
    ('SearchBar', SearchBar(controller: _controller)),
    ('multi-line', TextField(controller: _controller, maxLines: 4)),
  ]) {
    testWidgets('names a $name as a tap on it does', (tester) async {
      await _pumpField(tester, field: field);
      await tester.tap(find.byType(EditableText));
      await tester.pumpAndSettle();
      await waitForTugboatCaptureWork(tester);
      await tester.enterText(find.byType(EditableText), 'shoes');
      await tester.enterText(find.byType(EditableText), '');
      await tester.pump();

      final tap = _events('interaction').first.targetAnchor!;
      final anchor = _events('text_field_shortened').single.targetAnchor!;
      expect(anchor.fingerprint, isNotEmpty);
      expect(anchor.toJson(), tap.toJson());
    });
  }

  testWidgets('a clear button is seen after the field lost focus', (
    tester,
  ) async {
    await _pumpField(tester);
    await _type(tester, 'shoes');
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(_lengths(), [(5, 0)]);
  });

  testWidgets('counts characters as the user sees them', (tester) async {
    await _pumpField(tester);
    await _type(tester, 'abc👨‍👩‍👧‍👦');
    await _type(tester, 'abc');
    expect(_lengths(), isEmpty);
    await _type(tester, '');
    expect(_lengths(), [(3, 0)]);
  });

  testWidgets('a keyboard conversion is not a deletion', (tester) async {
    await _pumpField(tester);
    await _type(tester, 'a');
    _controller.value = const TextEditingValue(
      text: 'nihao',
      composing: TextRange(start: 0, end: 5),
    );
    _controller.value = const TextEditingValue(text: '你好');
    expect(_lengths(), isEmpty);
  });

  testWidgets('password and sensitive fields are skipped', (tester) async {
    var obscure = true;
    await _pumpField(
      tester,
      field: StatefulBuilder(
        builder: (context, setState) => TextField(
          controller: _controller,
          obscureText: obscure,
          onChanged: (_) => setState(() => obscure = false),
        ),
      ),
    );
    await _type(tester, 'hunter2');
    expect(obscure, isFalse);
    await _type(tester, '');
    expect(_lengths(), isEmpty);

    TugboatReplay.resetForTest();
    await tester.pumpWidget(const SizedBox());
    await _pumpField(
      tester,
      field: TugboatSensitive(child: TextField(controller: _controller)),
    );
    await _type(tester, 'shoes');
    await _type(tester, '');
    expect(_lengths(), isEmpty);
  });

  testWidgets('nothing is recorded unless enabled', (tester) async {
    await _pumpField(
      tester,
      config: _config.copyWith(captureTextShortening: false),
    );
    await _type(tester, 'shoes');
    await _type(tester, '');
    expect(_lengths(), isEmpty);
  });

  testWidgets('an unmounted field is released', (tester) async {
    await _pumpField(tester);
    await _type(tester, 'shoes');
    await tester.pumpWidget(const SizedBox());
    // ignore: invalid_use_of_protected_member
    expect(_controller.hasListeners, isFalse);
    _controller.clear();
  });
}
