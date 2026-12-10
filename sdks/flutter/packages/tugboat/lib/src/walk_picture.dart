import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Pictures of the app's own screen for a Device Farm walk, on request.
///
/// A walk launches a debug or profile build with the `tugboat_walk_pictures`
/// launch input ([TugboatLaunchOptions.walkPictures]); release builds never
/// read launch inputs, so they never answer. The Android plugin then listens
/// for the walk's `com.tugboat.WALK_PICTURE` broadcast and asks for one
/// picture per request ([take]): the app's pixels only, under the capture
/// boundary, one picture pixel per device pixel the app draws, lossless PNG,
/// with no masks. The system bars are not in it because they are not the
/// app's pixels.
///
/// A screen showing a platform view or a texture (video, maps, camera, web)
/// is not pictured: those pixels are not in Flutter's layer tree, so the
/// picture would have a blank hole. The answer says so (`platform_view`) and
/// the walk takes its own screen picture instead.
///
/// The same goes for another window on top of the app: a permission prompt,
/// a billing sheet, a photo picker, a plugin's native dialog or the
/// notification shade. Those are not in Flutter's layers either, so the
/// picture would show the screen underneath. They take the window's focus,
/// which Flutter reports as a lifecycle state other than
/// [AppLifecycleState.resumed]; the answer is then `other_window`. The
/// keyboard does not take focus, so it does not count.
abstract final class TugboatWalkPictures {
  TugboatWalkPictures._();

  static const MethodChannel channel = MethodChannel('tugboat/walk_picture');

  /// Answers the plugin's `take` calls with pictures under [boundaryKey], and
  /// tells it to start listening for the walk's requests. Never throws.
  static Future<void> listen({
    required GlobalKey boundaryKey,
    MethodChannel? channel,
  }) async {
    final target = channel ?? TugboatWalkPictures.channel;
    target.setMethodCallHandler((call) async {
      if (call.method != 'take') throw MissingPluginException(call.method);
      return take(boundaryKey);
    });
    try {
      await target.invokeMethod<void>('listen');
    } on MissingPluginException {
      // Not Android, or no plugin: nothing asks for pictures.
    } on PlatformException {
      // The host could not listen; the walk takes its own pictures.
    }
  }

  /// One picture of what is under [boundaryKey]: `{png, width, height}`, or
  /// `{error}` (`not_mounted`, `other_window`, `platform_view`,
  /// `capture_failed`). Never throws.
  static Future<Map<String, Object?>> take(GlobalKey boundaryKey) async {
    final render = boundaryKey.currentContext?.findRenderObject();
    if (render is! RenderRepaintBoundary || !render.attached) {
      return const {'error': 'not_mounted'};
    }
    // Unknown counts as not focused: the walk's own picture is never wrong.
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return const {'error': 'other_window'};
    }
    if (hasPlatformView(render)) return const {'error': 'platform_view'};
    try {
      final image = await render.toImage(pixelRatio: _drawnRatio(render));
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) return const {'error': 'capture_failed'};
        return {
          'png': bytes.buffer.asUint8List(),
          'width': image.width,
          'height': image.height,
        };
      } finally {
        image.dispose();
      }
    } catch (error) {
      debugPrint('TUGBOAT_WALK_PICTURE capture failed: $error');
      return const {'error': 'capture_failed'};
    }
  }

  /// The ratio of device pixels to the logical pixels [render] is laid out
  /// in: its render view's own, which a host binding that scales its UI
  /// through its `ViewConfiguration` (a fixed design width) sets apart from
  /// [ui.FlutterView.devicePixelRatio]. A picture at the view's ratio would
  /// be larger or smaller than the pixels the app shows.
  static double _drawnRatio(RenderObject render) {
    RenderObject? node = render;
    while (node != null && node is! RenderView) {
      node = node.parent;
    }
    return node is RenderView ? node.configuration.devicePixelRatio : 1.0;
  }

  /// Whether a platform view or a texture is under [root]. Any one counts,
  /// even one a covering route hides: a walk picture is then taken by the
  /// walk, never with a hole.
  static bool hasPlatformView(RenderObject root) {
    var found = false;
    void visit(RenderObject node) {
      if (found) return;
      if (node is PlatformViewRenderBox ||
          node is RenderAndroidView ||
          node is RenderUiKitView ||
          node is RenderAppKitView ||
          node is TextureBox) {
        found = true;
        return;
      }
      node.visitChildren(visit);
    }

    visit(root);
    return found;
  }
}
