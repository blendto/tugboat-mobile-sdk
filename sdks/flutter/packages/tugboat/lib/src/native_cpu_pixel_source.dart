import 'package:flutter/rendering.dart';

import 'capture_boundary.dart';
import 'native_capture.g.dart';
import 'native_capture_client.dart';
import 'screenshot_capture_backend.dart';
import 'screenshot_pixel_source.dart';

/// Pixels copied by the host from the engine surface, masked natively.
///
/// The masks are computed in Dart for the frame on screen when [acquire] is
/// called, and the host copies the surface after a platform-channel round
/// trip. If the boundary paints something new in between (a scroll, an
/// animation, a route change), the copy can show content outside its mask.
/// [acquire] reads the boundary's paint signature
/// ([tugboatSubtreePaintSignature]: retained pictures, transforms, opacity
/// and offsets of every layer under it) in the same synchronous turn as the
/// mask walk and again after each await. When it changed, the capture fails
/// closed with [ScreenshotCaptureFailureKind.maskStale] (`maskFailed`). The
/// Flutter fallback is not used then either: it reads the current layers,
/// which the masks do not describe. A frame that repaints nothing under the
/// boundary leaves the signature unchanged and does not fail the capture.
class NativeCpuExperimentalPixelSource implements ScreenshotPixelSource {
  NativeCpuExperimentalPixelSource({
    required this.client,
    required this.fallback,
    int Function(RenderRepaintBoundary boundary) paintSignature =
        tugboatSubtreePaintSignature,
  }) : _paintSignature = paintSignature;

  final NativeCaptureClient client;
  final ScreenshotPixelSource fallback;
  final int Function(RenderRepaintBoundary boundary) _paintSignature;

  /// The boundary's paint signature, or null when it cannot be read (a
  /// detached boundary), which never matches.
  int? _signatureOf(RenderRepaintBoundary boundary) {
    try {
      return _paintSignature(boundary);
    } catch (_) {
      return null;
    }
  }

  bool _repainted(RenderRepaintBoundary boundary, int? atMasks) {
    final now = _signatureOf(boundary);
    return atMasks == null || now == null || now != atMasks;
  }

  @override
  Future<ScreenshotPixelAcquisition> acquire(
    ScreenshotPixelRequest request,
  ) async {
    // Read in the same synchronous turn as the capturer's mask walk.
    final atMasks = _signatureOf(request.boundary);
    if (client.isDisabled) {
      return fallback.acquire(
        request.withFallback(client.lastFallbackReason ?? 'processingFailed'),
      );
    }
    final caps = await client.capabilities();
    if (_repainted(request.boundary, atMasks)) {
      return _stale(
        request,
        ScreenshotBackendTrace(
          requested: request.requestedBackend,
          resolved: TugboatScreenshotCaptureBackend.nativeCpuExperimental,
        ),
      );
    }
    if (!caps.nativeCaptureSupported) {
      return fallback.acquire(request.withFallback('unsupportedApi'));
    }
    final channelClock = Stopwatch()..start();
    final reply = await client.capture(_requestFor(request));
    channelClock.stop();
    final micros = channelClock.elapsedMicroseconds;
    if (!_isCancelled(reply.status) && _repainted(request.boundary, atMasks)) {
      return _stale(request, _nativeTrace(request, reply, micros));
    }
    return _resolve(request, reply, micros);
  }

  static bool _isCancelled(NativeCaptureStatus status) =>
      status == NativeCaptureStatus.cancelled ||
      status == NativeCaptureStatus.disposed;

  ScreenshotPixelAcquisition _stale(
    ScreenshotPixelRequest request,
    ScreenshotBackendTrace trace,
  ) => ScreenshotPixelAcquisition(
    disposition: ScreenshotPixelDisposition.failed,
    failure: ScreenshotCaptureFailureKind.maskStale,
    trace: trace,
  );

  Future<ScreenshotPixelAcquisition> _resolve(
    ScreenshotPixelRequest request,
    NativeCaptureResult reply,
    int platformChannelMicros,
  ) async {
    switch (reply.status) {
      case NativeCaptureStatus.ok:
        return _nativeFrame(
          request,
          reply,
          platformChannelMicros,
          ScreenshotPixelDisposition.captured,
        );
      case NativeCaptureStatus.skippedByDHash:
        return _nativeFrame(
          request,
          reply,
          platformChannelMicros,
          ScreenshotPixelDisposition.skipped,
        );
      case NativeCaptureStatus.cancelled:
      case NativeCaptureStatus.disposed:
        return ScreenshotPixelAcquisition(
          disposition: ScreenshotPixelDisposition.cancelled,
          failure: ScreenshotCaptureFailureKind.cancelled,
          trace: _nativeTrace(request, reply, platformChannelMicros),
        );
      case NativeCaptureStatus.unsupportedApi:
      case NativeCaptureStatus.unsupportedRenderMode:
      case NativeCaptureStatus.surfaceUnavailable:
      case NativeCaptureStatus.timeout:
      case NativeCaptureStatus.pixelCopyFailed:
      case NativeCaptureStatus.processingFailed:
        return fallback.acquire(request.withFallback(reply.status.name));
    }
  }

  NativeCaptureRequest _requestFor(ScreenshotPixelRequest request) {
    return NativeCaptureRequest(
      requestId: client.allocateRequestId(),
      pixelWidth: request.pixelWidth,
      pixelHeight: request.pixelHeight,
      force: request.force,
      lastDHash: request.lastDHash,
      masks: normalizeMaskRects(request.maskRects, request.logicalSize),
    );
  }

  ScreenshotPixelAcquisition _nativeFrame(
    ScreenshotPixelRequest request,
    NativeCaptureResult reply,
    int platformChannelMicros,
    ScreenshotPixelDisposition disposition,
  ) {
    return ScreenshotPixelAcquisition(
      disposition: disposition,
      bytes: reply.jpeg,
      contentHash: disposition == ScreenshotPixelDisposition.skipped
          ? ''
          : reply.contentHash,
      dHash: reply.dHash,
      width: reply.width,
      height: reply.height,
      masked: request.maskRects.isNotEmpty,
      skippedByDHash: disposition == ScreenshotPixelDisposition.skipped,
      captureMicros: 0,
      // Dart encodeMicros is the outer Pigeon round-trip. Nested native
      // stages already happened inside that interval; do not add them.
      encodeMicros: platformChannelMicros,
      trace: _nativeTrace(request, reply, platformChannelMicros),
    );
  }

  ScreenshotBackendTrace _nativeTrace(
    ScreenshotPixelRequest request,
    NativeCaptureResult reply,
    int platformChannelMicros,
  ) {
    return ScreenshotBackendTrace(
      requested: request.requestedBackend,
      resolved: TugboatScreenshotCaptureBackend.nativeCpuExperimental,
      coverage: reply.coverage?.name,
      renderMode: reply.renderMode.name,
      surfaceCopyMicros: reply.timings.surfaceCopyMicros,
      maskFillMicros: reply.timings.maskFillMicros,
      dHashMicros: reply.timings.dHashMicros,
      jpegMicros: reply.timings.jpegMicros,
      sha256Micros: reply.timings.sha256Micros,
      pixelReadbackMicros: reply.timings.pixelReadbackMicros,
      platformChannelMicros: platformChannelMicros,
    );
  }

  @override
  void resetSession() => client.resetSession();

  @override
  Future<void> dispose() async {
    await client.dispose();
    await fallback.dispose();
  }
}
