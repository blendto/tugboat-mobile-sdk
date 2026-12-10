import Foundation

/// The frame-size options of `Tugboat.start` (`src/captureSizing.ts` checks them first), from the raw
/// bridged values: a wrong type is the host's default, never thrown. Range checks (a non-positive ratio, a
/// scale outside (0, 1], the ratio's bound) are the host's `TugboatConfig` rules, which log one warning.
/// Android's `CaptureSizingOptions` reads the same way.
enum CaptureSizingOptions {
  static let defaultPixelRatio = 0.75
  static let defaultDegradedScale = 0.8

  static func pixelRatio(_ value: Any?) -> Double { number(value) ?? defaultPixelRatio }

  static func degradedScale(_ value: Any?) -> Double { number(value) ?? defaultDegradedScale }

  /// Whole pixels; nil (no limit) unless a finite number of at least one pixel.
  static func limit(_ value: Any?) -> Int? {
    guard let number = number(value), number.isFinite, number >= 1 else { return nil }
    return Int(min(number, Double(Int32.max)))
  }

  /// A JavaScript number (an `NSNumber` that is not a boolean); any other type is nil.
  static func number(_ value: Any?) -> Double? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number.doubleValue
  }
}
