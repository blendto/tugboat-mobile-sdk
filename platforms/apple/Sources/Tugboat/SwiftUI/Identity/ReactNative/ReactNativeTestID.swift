import Foundation

/// Which React Native `testID`s may name a path segment: the schema 8 floor of the design note
/// ("React Native canonicalization", rules a to g), tested on the raw value. Both hosts pass the same
/// fixture file (`conformance/fingerprint/react_native_testid/usable.json`). The floor is frozen for
/// schema 8; a new rule is a fingerprint schema bump.
enum ReactNativeTestID {
  private static let maxBytes = 64
  private static let digitRun = try! NSRegularExpression(pattern: "[0-9]{4,}")
  private static let hexRun = try! NSRegularExpression(pattern: "[0-9a-fA-F]{16,}")
  private static let uuid = try! NSRegularExpression(
    pattern: "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")

  /// `raw` when usable, else nil.
  static func usable(_ raw: String?) -> String? {
    guard let raw = raw, !raw.isEmpty else { return nil }
    if raw.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) { return nil }
    if raw.utf8.count > maxBytes || raw.contains("@") { return nil }
    let whole = NSRange(raw.startIndex..., in: raw)
    for rule in [digitRun, uuid, hexRun] where rule.firstMatch(in: raw, range: whole) != nil {
      return nil
    }
    return raw
  }

  /// `%`, `#` and `/` percent-escaped, for a segment name.
  static func escaped(_ name: String) -> String {
    name.replacingOccurrences(of: "%", with: "%25")
      .replacingOccurrences(of: "#", with: "%23")
      .replacingOccurrences(of: "/", with: "%2F")
  }
}
