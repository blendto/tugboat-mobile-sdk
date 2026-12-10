import CoreGraphics

/// The size of the captured window in points, read once in the capture's
/// draw turn: the capture boundary, the space of mask rectangles and
/// pointer facts, and the basis of the frame's pixel size.
struct CaptureGeometry: Equatable {
  private static let minScale = 0.1

  let width: Double
  let height: Double

  /// Nil when the window has no size.
  init?(width: Double, height: Double) {
    guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
    self.width = width
    self.height = height
  }

  /// The boundary at the window's origin.
  var boundaryRect: BoundaryRect {
    BoundaryRect(x: 0, y: 0, width: width, height: height)
  }

  /// JPEG pixels per point for a request, as Flutter sizes a frame:
  /// `sizing.pixelRatio`, lowered so a window of `size` points fits
  /// `sizing.maxWidth` x `sizing.maxHeight` and to the screen's own
  /// `screenScale` (never upscaled), times the engine's `scale` bounded to
  /// [0.1, 1]. Masks are drawn in points and pointer facts are in points,
  /// so neither depends on the ratio.
  static func pixelsPerPoint(
    scale: Double, sizing: CaptureSizing = .default, size: CGSize? = nil, screenScale: Double? = nil
  ) -> Double {
    var ratio = sizing.pixelRatio
    if let size {
      if let maxWidth = sizing.maxWidth, size.width > 0 { ratio = min(ratio, Double(maxWidth) / Double(size.width)) }
      if let maxHeight = sizing.maxHeight, size.height > 0 {
        ratio = min(ratio, Double(maxHeight) / Double(size.height))
      }
    }
    if let screenScale, screenScale.isFinite, screenScale > 0 { ratio = min(ratio, screenScale) }
    let bounded = scale.isFinite ? min(max(scale, minScale), 1) : 1
    return ratio * bounded
  }
}
