// BLE-680: content the `media` dimension must mask beyond `RenderImage`
// (decoration images, textures, platform views, a childless `CustomPaint`),
// and text with `TextOverflow.visible` masked where it paints.
//
// The rect lists come from the real ScreenshotCapturer mask walk, taken from
// the request it hands to its pixel source.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/anchors.dart';
import 'package:tugboat/src/capture_boundary.dart';
import 'package:tugboat/src/screenshot_capture_backend.dart';
import 'package:tugboat/src/screenshot_capturer.dart';
import 'package:tugboat/src/screenshot_mask_level.dart';
import 'package:tugboat/src/screenshot_pixel_source.dart';

class _RecordingPixelSource implements ScreenshotPixelSource {
  final requests = <ScreenshotPixelRequest>[];

  @override
  Future<ScreenshotPixelAcquisition> acquire(
    ScreenshotPixelRequest request,
  ) async {
    requests.add(request);
    return const ScreenshotPixelAcquisition(
      disposition: ScreenshotPixelDisposition.failed,
      failure: ScreenshotCaptureFailureKind.readbackFailed,
      trace: ScreenshotBackendTrace.flutter(),
    );
  }

  @override
  void resetSession() {}

  @override
  Future<void> dispose() async {}
}

class _FakePlatformViewController extends PlatformViewController {
  @override
  int get viewId => 7;

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async {}

  @override
  Future<void> clearFocus() async {}

  @override
  Future<void> dispose() async {}
}

class _TextPainterPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final painter = TextPainter(
      text: const TextSpan(text: 'jane@example.com'),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, Offset.zero);
    painter.dispose();
  }

  @override
  bool shouldRepaint(_TextPainterPainter oldDelegate) => false;
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

final _memoryImage = MemoryImage(_png);

/// Serves [_png] for every key, so an `AssetImage` resolves in a test.
class _PngBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(_png);
}

Future<List<Rect>> _masks(
  WidgetTester tester,
  TugboatScreenshotMaskLevel level,
  Widget body,
) async {
  final boundaryKey = GlobalKey();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TugboatCaptureBoundary(
          key: boundaryKey,
          child: Align(alignment: Alignment.topLeft, child: body),
        ),
      ),
    ),
  );
  await tester.pump();
  final source = _RecordingPixelSource();
  final capturer = ScreenshotCapturer(
    boundaryKey: boundaryKey,
    maskLevel: level,
    anchorResolver: AnchorResolver(rootKey: boundaryKey),
    pixelRatio: 1,
    pixelSource: source,
  );
  addTearDown(capturer.dispose);
  await capturer.captureAttempt(waitForFrame: false);
  expect(source.requests, hasLength(1), reason: 'the capture reached pixels');
  return source.requests.single.maskRects;
}

bool _covers(List<Rect> masks, Rect target) => masks.any(
  (m) =>
      m.left <= target.left + 0.5 &&
      m.top <= target.top + 0.5 &&
      m.right >= target.right - 0.5 &&
      m.bottom >= target.bottom - 0.5,
);

Rect _boundsOf(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  final boundary = tester.renderObject<RenderBox>(
    find.byType(TugboatCaptureBoundary),
  );
  return MatrixUtils.transformRect(
    box.getTransformTo(boundary),
    Offset.zero & box.size,
  );
}

const _key = ValueKey('target');

Future<bool> _isMasked(
  WidgetTester tester,
  TugboatScreenshotMaskLevel level,
  Widget body,
) async {
  final masks = await _masks(tester, level, body);
  return _covers(masks, _boundsOf(tester, find.byKey(_key)));
}

const _default = TugboatScreenshotMaskLevel.allTextAndMedia;

void main() {
  group('decoration images are media', () {
    testWidgets('CircleAvatar.backgroundImage', (tester) async {
      expect(
        await _isMasked(
          tester,
          _default,
          CircleAvatar(key: _key, radius: 30, backgroundImage: _memoryImage),
        ),
        isTrue,
      );
    });

    testWidgets('CircleAvatar.foregroundImage', (tester) async {
      expect(
        await _isMasked(
          tester,
          _default,
          CircleAvatar(key: _key, radius: 30, foregroundImage: _memoryImage),
        ),
        isTrue,
      );
    });

    testWidgets('a Container with a DecorationImage', (tester) async {
      expect(
        await _isMasked(
          tester,
          _default,
          Container(
            key: _key,
            width: 60,
            height: 40,
            decoration: BoxDecoration(
              image: DecorationImage(image: _memoryImage),
            ),
          ),
        ),
        isTrue,
      );
    });

    testWidgets('a ShapeDecoration image', (tester) async {
      expect(
        await _isMasked(
          tester,
          _default,
          DecoratedBox(
            key: _key,
            decoration: ShapeDecoration(
              shape: const CircleBorder(),
              image: DecorationImage(image: _memoryImage),
            ),
            child: const SizedBox(width: 60, height: 40),
          ),
        ),
        isTrue,
      );
    });

    testWidgets('Ink.image', (tester) async {
      expect(
        await _isMasked(
          tester,
          _default,
          Material(
            child: Ink.image(
              key: _key,
              image: _memoryImage,
              width: 60,
              height: 40,
            ),
          ),
        ),
        isTrue,
      );
    });

    testWidgets('a plain colored decoration is not media', (tester) async {
      expect(
        await _isMasked(
          tester,
          _default,
          Container(key: _key, width: 60, height: 40, color: Colors.blue),
        ),
        isFalse,
      );
    });

    testWidgets('allText leaves a decoration image visible', (tester) async {
      expect(
        await _isMasked(
          tester,
          TugboatScreenshotMaskLevel.allText,
          CircleAvatar(key: _key, radius: 30, backgroundImage: _memoryImage),
        ),
        isFalse,
      );
    });

    testWidgets('nonAssetImagesOnly masks a non-asset decoration image', (
      tester,
    ) async {
      expect(
        await _isMasked(
          tester,
          TugboatScreenshotMaskLevel.nonAssetImagesOnly,
          CircleAvatar(key: _key, radius: 30, backgroundImage: _memoryImage),
        ),
        isTrue,
      );
    });

    testWidgets(
      'nonAssetImagesOnly leaves a bundled asset decoration visible',
      (tester) async {
        expect(
          await _isMasked(
            tester,
            TugboatScreenshotMaskLevel.nonAssetImagesOnly,
            Container(
              key: _key,
              width: 60,
              height: 40,
              decoration: BoxDecoration(
                image: DecorationImage(
                  image: ExactAssetImage('assets/bg.png', bundle: _PngBundle()),
                ),
              ),
            ),
          ),
          isFalse,
        );
      },
    );
  });

  group('surfaces the SDK cannot see into', () {
    Widget texture() => const SizedBox(
      key: _key,
      width: 80,
      height: 45,
      child: Texture(textureId: 3),
    );

    Widget platformView() => SizedBox(
      key: _key,
      width: 80,
      height: 45,
      child: PlatformViewSurface(
        controller: _FakePlatformViewController(),
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
      ),
    );

    for (final level in TugboatScreenshotMaskLevel.values) {
      final masked = level != TugboatScreenshotMaskLevel.explicitOnly;
      testWidgets('a Texture at ${level.name}', (tester) async {
        expect(await _isMasked(tester, level, texture()), masked);
      });

      testWidgets('a platform view at ${level.name}', (tester) async {
        expect(await _isMasked(tester, level, platformView()), masked);
      });
    }
  });

  group('a childless CustomPaint is media', () {
    Widget painted() => CustomPaint(
      key: _key,
      size: const Size(120, 20),
      painter: _TextPainterPainter(),
    );

    testWidgets('masked at allTextAndMedia', (tester) async {
      expect(await _isMasked(tester, _default, painted()), isTrue);
    });

    testWidgets('a foregroundPainter with no child too', (tester) async {
      expect(
        await _isMasked(
          tester,
          _default,
          CustomPaint(
            key: _key,
            size: const Size(120, 20),
            foregroundPainter: _TextPainterPainter(),
          ),
        ),
        isTrue,
      );
    });

    testWidgets('not masked at allText', (tester) async {
      expect(
        await _isMasked(tester, TugboatScreenshotMaskLevel.allText, painted()),
        isFalse,
      );
    });

    testWidgets('a scrollbar does not mask the list it wraps', (tester) async {
      final masks = await _masks(
        tester,
        _default,
        SizedBox(
          key: _key,
          width: 200,
          height: 200,
          child: Scrollbar(
            thumbVisibility: true,
            child: ListView(
              children: const [
                SizedBox(height: 400, child: ColoredBox(color: Colors.red)),
              ],
            ),
          ),
        ),
      );
      final list = _boundsOf(tester, find.byKey(_key));
      expect(
        masks.where((m) => m.width * m.height > list.width * list.height / 2),
        isEmpty,
      );
    });
  });

  group('overflowing text is masked where it paints', () {
    testWidgets('a softWrap: false line past its box', (tester) async {
      final masks = await _masks(
        tester,
        _default,
        const SizedBox(
          width: 40,
          child: Text(
            'jane.doe@example.com jane.doe@example.com',
            key: _key,
            softWrap: false,
            overflow: TextOverflow.visible,
          ),
        ),
      );
      final box = _boundsOf(tester, find.byKey(_key));
      expect(box.width, 40);
      expect(
        masks.map((m) => m.width).reduce((a, b) => a > b ? a : b),
        greaterThan(200),
      );
      expect(_covers(masks, box), isTrue);
    });

    testWidgets('lines past a fixed height', (tester) async {
      final masks = await _masks(
        tester,
        _default,
        const SizedBox(
          width: 60,
          height: 14,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxHeight: 14,
            child: Text(
              'line one line two line three line four',
              key: _key,
              overflow: TextOverflow.visible,
            ),
          ),
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.byKey(_key), matching: find.byType(RichText)),
      );
      expect(paragraph.size.height, 14);
      expect(
        masks.map((m) => m.height).reduce((a, b) => a > b ? a : b),
        greaterThan(14 * 2),
      );
    });

    testWidgets('clipped text keeps its box', (tester) async {
      final masks = await _masks(
        tester,
        _default,
        const SizedBox(
          width: 40,
          child: Text(
            'jane.doe@example.com jane.doe@example.com',
            key: _key,
            softWrap: false,
          ),
        ),
      );
      expect(masks.map((m) => m.width).reduce((a, b) => a > b ? a : b), 40);
    });
  });
}
