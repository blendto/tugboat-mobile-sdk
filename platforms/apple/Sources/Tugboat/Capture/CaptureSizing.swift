/// The checked frame-size options of `TugboatConfig`, with Flutter's
/// `TugboatReplayConfig` names and meaning (Android's `CaptureSizing`):
///
/// - `pixelRatio` (`capturePixelRatio`): JPEG pixels per point before the
///   engine's degraded scale. A non-finite, zero or negative value is
///   `defaultPixelRatio`; above `maxPixelRatio` it is that bound. At capture
///   time it is also never above the screen's own scale, so a frame is never
///   upscaled.
/// - `maxWidth` / `maxHeight` (`captureMaxWidth` / `captureMaxHeight`): lower
///   the ratio so the frame is at most this many pixels wide / tall before the
///   degraded scale. Nil, zero or negative: no limit.
/// - `degradedScale` (`degradedCaptureScale`): the engine's
///   `capture.degradedScale`, applied while the screenshot budget is degraded.
///   Outside (0, 1] or non-finite: `defaultDegradedScale`.
///
/// `problems` lists each value that was replaced, for one warning at `start`.
struct CaptureSizing: Equatable {
  /// Flutter `TugboatReplayConfig.capturePixelRatio` default.
  static let defaultPixelRatio = 0.75
  /// The highest ratio accepted: iPhone screens have at most 3 pixels per point; Android's densest 4 per dp.
  static let maxPixelRatio = 4.0
  /// Flutter `TugboatReplayConfig.degradedCaptureScale` default (the engine's own).
  static let defaultDegradedScale = 0.8
  static let `default` = CaptureSizing(
    pixelRatio: defaultPixelRatio, maxWidth: nil, maxHeight: nil, degradedScale: defaultDegradedScale, problems: [])

  let pixelRatio: Double
  let maxWidth: Int?
  let maxHeight: Int?
  let degradedScale: Double
  let problems: [String]

  init(config: TugboatConfig) {
    self.init(
      pixelRatio: config.capturePixelRatio,
      maxWidth: config.captureMaxWidth,
      maxHeight: config.captureMaxHeight,
      degradedScale: config.degradedCaptureScale)
  }

  init(pixelRatio: Double, maxWidth: Int?, maxHeight: Int?, degradedScale: Double) {
    var problems: [String] = []
    if !pixelRatio.isFinite || pixelRatio <= 0 {
      problems.append("capturePixelRatio \(pixelRatio) is not a positive number; using \(Self.defaultPixelRatio)")
      self.pixelRatio = Self.defaultPixelRatio
    } else if pixelRatio > Self.maxPixelRatio {
      problems.append("capturePixelRatio \(pixelRatio) is above \(Self.maxPixelRatio); using \(Self.maxPixelRatio)")
      self.pixelRatio = Self.maxPixelRatio
    } else {
      self.pixelRatio = pixelRatio
    }
    func limit(_ name: String, _ value: Int?) -> Int? {
      guard let value else { return nil }
      guard value > 0 else {
        problems.append("\(name) \(value) is not positive; no limit")
        return nil
      }
      return value
    }
    self.maxWidth = limit("captureMaxWidth", maxWidth)
    self.maxHeight = limit("captureMaxHeight", maxHeight)
    if degradedScale.isFinite, degradedScale > 0, degradedScale <= 1 {
      self.degradedScale = degradedScale
    } else {
      problems.append(
        "degradedCaptureScale \(degradedScale) is not in (0, 1]; using \(Self.defaultDegradedScale)")
      self.degradedScale = Self.defaultDegradedScale
    }
    self.problems = problems
  }

  private init(pixelRatio: Double, maxWidth: Int?, maxHeight: Int?, degradedScale: Double, problems: [String]) {
    self.pixelRatio = pixelRatio
    self.maxWidth = maxWidth
    self.maxHeight = maxHeight
    self.degradedScale = degradedScale
    self.problems = problems
  }
}
