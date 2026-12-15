import Foundation

#if canImport(Tugboat)
@_spi(TugboatAdapters) import Tugboat
#endif

/// React Native's JavaScript errors (BLE-658): `Tugboat.captureException` and the JavaScript hooks
/// send an error as parts (`src/errorTracking.ts`), recorded through `TugboatAdapters.captureException`.
enum ReactNativeErrors {
  /// `errorTracking` of the `start` config, as JavaScript checked it.
  struct Options: Equatable {
    var uncaughtExceptions = false
    var unhandledRejections = false
    var dropMessages = false
    var buildId: String?

    init(uncaughtExceptions: Bool = false, unhandledRejections: Bool = false, dropMessages: Bool = false, buildId: String? = nil) {
      self.uncaughtExceptions = uncaughtExceptions
      self.unhandledRejections = unhandledRejections
      self.dropMessages = dropMessages
      self.buildId = buildId
    }

    /// Only a boolean `true` turns a hook on; a `messages` value other than `keep` drops messages.
    init(_ raw: Any?) {
      guard let map = raw as? [String: Any] else { return }
      let autocapture = map["autocapture"] as? [String: Any]
      uncaughtExceptions = isTrue(autocapture?["uncaughtExceptions"])
      unhandledRejections = isTrue(autocapture?["unhandledRejections"])
      if let messages = map["messages"], !(messages is NSNull) { dropMessages = (messages as? String) != "keep" }
      let trimmed = (map["buildId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      buildId = trimmed?.isEmpty == false ? trimmed : nil
    }
  }

  private struct State {
    var buildId: String?
    var recordsUncaughtJs = false
  }

  private static let lock = NSLock()
  private static var state = State()

  /// The `buildId` of JavaScript errors: the config's, else `<appId>@<version>+<buildNumber>`.
  static var buildId: String? {
    lock.lock()
    defer { lock.unlock() }
    return state.buildId
  }

  static func configure(_ options: Options, app: TugboatConfig.App) {
    lock.lock()
    state.buildId = options.buildId ?? defaultBuildId(app)
    state.recordsUncaughtJs = options.uncaughtExceptions
    lock.unlock()
    // React Native raises a fatal JavaScript error as an `RCTFatalException` after the JavaScript handler
    // recorded it: the native hook passes it on without recording it a second time.
    TugboatAdapters.setUncaughtExceptionFilter(options.uncaughtExceptions ? { isReactNativeRethrow($0) } : nil)
  }

  static func defaultBuildId(_ app: TugboatConfig.App) -> String {
    "\(app.appId)@\(app.version)+\(app.buildNumber)"
  }

  /// `RCTFatal`'s exception (`RCTFatalException: <message>`) while the JavaScript handler records.
  static func isReactNativeRethrow(_ exception: NSException) -> Bool {
    lock.lock()
    let records = state.recordsUncaughtJs
    lock.unlock()
    return records && exception.name.rawValue.hasPrefix("RCTFatalException")
  }

  /// `{exceptions: [{type, value?, stack?}], mechanism, handled, fatal, properties?}`; true when recorded.
  static func capture(_ input: NSDictionary) -> Bool {
    let parts = parts(input["exceptions"])
    guard !parts.isEmpty else { return false }
    let mechanism = (input["mechanism"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    var properties: [String: Any]?
    if let raw = input["properties"] as? NSDictionary, raw.count > 0 {
      var bag: [String: Any] = [:]
      for (key, value) in raw {
        if let key = key as? String { bag[key] = wholeNumbers(value) }
      }
      properties = bag
    }
    TugboatAdapters.captureException(
      parts, mechanism: mechanism ?? "manual", handled: isTrue(input["handled"]), fatal: isTrue(input["fatal"]),
      buildId: buildId, properties: properties)
    return true
  }

  /// The bridge hands every JavaScript number over as a double: a whole one within ±2^53 becomes an
  /// integer, so `attempt: 2` is recorded as `2`, not `2.0` (as on Android).
  static func wholeNumbers(_ value: Any) -> Any {
    switch value {
    case let number as NSNumber:
      if CFGetTypeID(number) == CFBooleanGetTypeID() { return number }
      let double = number.doubleValue
      if double.rounded() == double, abs(double) <= 9_007_199_254_740_991 { return NSNumber(value: Int64(double)) }
      return number
    case let map as NSDictionary:
      var out: [String: Any] = [:]
      for (key, item) in map {
        if let key = key as? String { out[key] = wholeNumbers(item) }
      }
      return out
    case let list as NSArray:
      return list.map { wholeNumbers($0) }
    default:
      return value
    }
  }

  static func parts(_ raw: Any?) -> [TugboatAdapters.ExceptionPart] {
    guard let list = raw as? [Any] else { return [] }
    return list.compactMap { entry in
      guard let map = entry as? [String: Any],
        let type = map["type"] as? String, !type.trimmingCharacters(in: .whitespaces).isEmpty
      else { return nil }
      return TugboatAdapters.ExceptionPart(type: type, value: map["value"] as? String, rawStack: map["stack"] as? String)
    }
  }
}

/// A JavaScript `true` (an `NSNumber` boolean), never a number 1.
private func isTrue(_ value: Any?) -> Bool {
  guard let number = value as? NSNumber else { return false }
  return CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
}
