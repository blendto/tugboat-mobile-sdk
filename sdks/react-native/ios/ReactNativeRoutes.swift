import Foundation

/// `networkRoutes` / `networkUnmatchedRoutes` (BLE-671): the route a recorded call gets, decided in
/// native code for every request (no JavaScript runs per request). The iOS half of
/// `RoutePatterns.kt`: the same rules and the same cases (`conformance/network/route_patterns.json`).
/// See that file for the full description; in short:
///
/// - A pattern is a path of plain segments: `/orders/:id`. `:name` matches exactly one path
///   segment, every other segment matches literally (case-sensitive), the first match wins, and the
///   call is recorded with the PATTERN as its route.
/// - A path no pattern matches is recorded as its path (`path`, the default and the behaviour before
///   this option) or not at all (`drop`).
/// - Only the path is read, never the query. It is normalised first as the engine normalises the path
///   it is sent for the error-body URL rules (`normalizePath`, a port of `normalize_url_path`, run
///   against `conformance/url_path_vectors.json`), then one trailing `/` is ignored. A segment that
///   still holds a `%` escape is one segment and matches `:name`.
/// - A pattern with a `?`, `#` or `%`, a host, an empty or dot segment, or a character a path does not
///   keep as typed is refused: skipped, with one warning, and `drop` is turned on so a refused pattern
///   never records the raw path it was written to replace. (A well-formed pattern that matches nothing
///   does not turn it on: its paths are recorded under `path`.) A `networkRoutes` that is not an array of strings
///   or a `networkUnmatchedRoutes` that is neither `path` nor `drop` fails closed the same way.
///
/// This file imports nothing from the Swift host, so the example's unit tests compile it on its own.
struct ReactNativeRoutes {
  /// A `:name` segment (`literal` nil) or a literal one.
  struct Segment: Equatable {
    let literal: String?
  }

  /// Every path is recorded as it is: the default.
  static let none = ReactNativeRoutes(patterns: [], routes: [], dropUnmatched: false, warning: nil)

  /// The engine's `Limits::kMaxRouteLength`: a longer route is not recorded.
  static let maxRouteLength = 256

  private let patterns: [[Segment]]
  private let routes: [String]
  private let dropUnmatched: Bool
  /// One warning for the options, or nil when they are fine.
  let warning: String?

  /// From the raw option values: `networkRoutes` (nil: unset) and `networkUnmatchedRoutes` (nil: `path`).
  static func from(networkRoutes: Any?, networkUnmatchedRoutes: Any?) -> ReactNativeRoutes {
    var drop = false
    var problems: [String] = []
    switch unset(networkUnmatchedRoutes) {
    case nil: break
    case let text as String where text == "path": break
    case let text as String where text == "drop": drop = true
    case let other?:
      drop = true
      problems.append("networkUnmatchedRoutes must be \"path\" or \"drop\" (got \(describe(other)))")
    }
    var compiled: [[Segment]] = []
    var kept: [String] = []
    if let value = unset(networkRoutes) {
      if let list = value as? [Any], list.allSatisfy({ $0 is String }) {
        for pattern in list.compactMap({ $0 as? String }) {
          if let segments = compile(pattern) {
            compiled.append(segments)
            kept.append(recordedRoute(pattern))
          } else {
            drop = true
            problems.append("refused route pattern \(describe(pattern))")
          }
        }
      } else {
        drop = true
        problems.append("networkRoutes must be an array of strings")
      }
    }
    let warning: String? =
      problems.isEmpty
      ? nil
      : problems.joined(separator: "; ")
        + ". A route pattern is a path such as /orders/:id: no query (?), fragment (#), percent escape (%) or host. "
        + "Paths no pattern matches are not recorded until this is fixed."
    if compiled.isEmpty && !drop { return none }
    return ReactNativeRoutes(patterns: compiled, routes: kept, dropUnmatched: drop, warning: warning)
  }

  /// The route to record for `rawPath`, the raw percent-encoded URL path (`percentEncodedPath`): the
  /// matching pattern, the path itself when nothing matches and unmatched paths are recorded, or nil:
  /// record nothing.
  func route(_ rawPath: String) -> String? {
    if patterns.isEmpty { return dropUnmatched ? nil : rawPath }
    let segments = ReactNativeRoutes.pathSegments(ReactNativeRoutes.normalizePath(rawPath))
    for (index, pattern) in patterns.enumerated() where ReactNativeRoutes.matches(pattern, segments) {
      return routes[index]
    }
    return dropUnmatched ? nil : rawPath
  }

  private static func matches(_ pattern: [Segment], _ segments: [String]) -> Bool {
    guard pattern.count == segments.count else { return false }
    for (index, segment) in pattern.enumerated() {
      if let literal = segment.literal, literal != segments[index] { return false }
    }
    return true
  }

  /// The route a call is recorded with: the pattern as written, minus one trailing `/` (matching ignores it).
  static func recordedRoute(_ pattern: String) -> String {
    pattern.utf16.count > 1 && pattern.hasSuffix("/") ? String(pattern.dropLast()) : pattern
  }

  /// The compiled pattern, or nil when it is refused.
  static func compile(_ pattern: String) -> [Segment]? {
    let scalars = Array(pattern.unicodeScalars)
    if pattern.utf16.count > maxRouteLength || scalars.isEmpty || scalars[0] != "/" { return nil }
    if !scalars.allSatisfy(isPathCharacter) { return nil }
    var body = Substring(pattern)
    body.removeFirst()
    if body.hasSuffix("/") { body.removeLast() }
    if body.isEmpty { return pattern == "/" ? [] : nil }
    var segments: [Segment] = []
    for part in body.split(separator: "/", omittingEmptySubsequences: false) {
      if part.isEmpty || part == "." || part == ".." { return nil }
      if part.first == ":" {
        if !isParameterName(Array(part.unicodeScalars.dropFirst())) { return nil }
        segments.append(Segment(literal: nil))
      } else {
        segments.append(Segment(literal: String(part)))
      }
    }
    return segments
  }

  private static func isParameterName(_ name: [Unicode.Scalar]) -> Bool {
    guard let first = name.first, isAlpha(first) || first == "_" else { return false }
    return name.dropFirst().allSatisfy { isAlnum($0) || $0 == "_" }
  }

  /// Unreserved, sub-delimiters, `:` and `@`, and `/`: what a path keeps as typed (no `%`, `?`, `#`, `[`, `]`).
  private static func isPathCharacter(_ c: Unicode.Scalar) -> Bool {
    c == "/" || c == ":" || c == "@" || c == "-" || c == "." || c == "_" || c == "~" || isAlnum(c)
      || "!$&'()*+,;=".unicodeScalars.contains(c)
  }

  private static func isAlpha(_ c: Unicode.Scalar) -> Bool {
    (c >= "a" && c <= "z") || (c >= "A" && c <= "Z")
  }

  private static func isAlnum(_ c: Unicode.Scalar) -> Bool {
    isAlpha(c) || (c >= "0" && c <= "9")
  }

  /// `NSNull` (JSON null over the bridge) is unset.
  private static func unset(_ value: Any?) -> Any? {
    guard let value = value, !(value is NSNull) else { return nil }
    return value
  }

  private static func describe(_ value: Any) -> String {
    let text = "\(value)"
    return "\"" + (text.count > 60 ? String(text.prefix(60)) + "..." : text) + "\""
  }

  /// The segments of an already normalised path (one trailing `/` ignored).
  static func pathSegments(_ normalized: String) -> [String] {
    var body = Substring(normalized)
    if body.hasPrefix("/") { body.removeFirst() }
    if body.hasSuffix("/") { body.removeLast() }
    if body.isEmpty { return [] }
    return body.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
  }

  private static func hexValue(_ byte: UInt8) -> Int? {
    switch byte {
    case 0x30...0x39: return Int(byte) - 0x30
    case 0x61...0x66: return Int(byte) - 0x61 + 10
    case 0x41...0x46: return Int(byte) - 0x41 + 10
    default: return nil
    }
  }

  private static func isUnreservedByte(_ byte: UInt8) -> Bool {
    byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E || (byte >= 0x30 && byte <= 0x39)
      || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
  }

  /// A URL path as the engine reads it for the error-body URL rules: a port of `normalize_url_path`
  /// (`core/session-engine/src/evidence_url_rules.cpp`). Escapes of unreserved characters are decoded
  /// (`%61` to `a`, `%2e` to `.`), `[` and `]` encoded, `.` and `..` segments resolved (RFC 3986,
  /// before runs of `/` collapse), runs of `/` collapsed, and `/` when empty. Case is left alone.
  static func normalizePath(_ raw: String) -> String {
    let bytes = Array(raw.utf8)
    var path: [UInt8] = []
    var i = 0
    while i < bytes.count {
      let byte = bytes[i]
      if byte == 0x25, i + 2 < bytes.count, let high = hexValue(bytes[i + 1]), let low = hexValue(bytes[i + 2]) {
        let decoded = UInt8(high * 16 + low)
        if isUnreservedByte(decoded) {
          path.append(decoded)
        } else {
          path.append(contentsOf: bytes[i..<(i + 3)])
        }
        i += 3
      } else {
        switch byte {
        case 0x5B: path.append(contentsOf: Array("%5B".utf8))
        case 0x5D: path.append(contentsOf: Array("%5D".utf8))
        default: path.append(byte)
        }
        i += 1
      }
    }
    var rest = path[...]
    if rest.first == 0x2F { rest = rest.dropFirst() }
    var kept: [ArraySlice<UInt8>] = []
    var trailingDot = false
    var start = rest.startIndex
    while start <= rest.endIndex {
      let end = rest[start...].firstIndex(of: 0x2F) ?? rest.endIndex
      let segment = rest[start..<end]
      let isDot = segment.elementsEqual([0x2E])
      let isDotDot = segment.elementsEqual([0x2E, 0x2E])
      trailingDot = segment.isEmpty || isDot || isDotDot
      if isDotDot {
        if !kept.isEmpty { kept.removeLast() }
      } else if !isDot {
        kept.append(segment)
      }
      start = end + 1
    }
    var out: [UInt8] = []
    for segment in kept where !segment.isEmpty {
      out.append(0x2F)
      out.append(contentsOf: segment)
    }
    if trailingDot && !out.isEmpty { out.append(0x2F) }
    return out.isEmpty ? "/" : String(decoding: out, as: UTF8.self)
  }
}
