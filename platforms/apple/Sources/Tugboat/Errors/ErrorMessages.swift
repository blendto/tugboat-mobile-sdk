import Foundation

/// The `evidence.error` input (core/session-engine/docs/evidence-messages.md
/// section 6.1) and the host obligations of section 6.4: the cause chain is
/// cut at 11 entries, `value` at 1025 UTF-16 units and `raw` at 129 lines,
/// then 16388 UTF-8 bytes, so the engine sees every cut it must count. The
/// engine applies every limit and the message policy.
enum ErrorMessages {
  static let type = "evidence.error"

  /// Entries sent: the engine reads 10 and counts the 11th as dropped.
  static let maxExceptionsSent = 11
  /// `value` is sent cut to this many UTF-16 units (the limit plus one).
  static let valueUnitsSent = 1025
  /// `raw` is sent cut to this many lines (the limit plus one).
  static let rawLinesSent = 129
  /// Then to the complete characters of this many UTF-8 bytes.
  static let rawBytesSent = 16388

  enum Level: String {
    /// The app survived it.
    case error
    /// An uncaught exception that ends the process.
    case fatal
  }

  /// Mechanism types this host sends (the list is open).
  enum Mechanism {
    static let manual = "manual"
    static let nsexception = "nsexception"
  }

  /// One `exceptions` entry before elision.
  struct Exception: Equatable {
    var type: String
    var value: String?
    var mechanism: String
    var handled: Bool
    var stack: String?
  }

  /// `{level, messages, exceptions, buildId?, properties?}`; the fact time is
  /// the message's `at`. Under `drop` no `value` is sent.
  static func input(
    level: Level, messages: TugboatConfig.ErrorTracking.Messages, exceptions: [Exception], buildId: String?,
    properties: [String: Any]?
  ) -> String {
    var out = "{\"level\":" + JSONText.quoted(level.rawValue)
    out += ",\"messages\":" + JSONText.quoted(messages.wireValue)
    out += ",\"exceptions\":["
    out += exceptions.prefix(maxExceptionsSent).map { entry($0, messages: messages) }.joined(separator: ",")
    out += "]"
    if let buildId = buildId, !buildId.isEmpty {
      out += ",\"buildId\":" + JSONText.quoted(buildId)
    }
    if let properties = properties, !properties.isEmpty {
      out += ",\"properties\":" + EvidenceEncoder.parameters(HostParameters.apply(.allowAll, to: properties))
    }
    return out + "}"
  }

  private static func entry(_ exception: Exception, messages: TugboatConfig.ErrorTracking.Messages) -> String {
    var out = "{\"type\":" + JSONText.quoted(exception.type)
    if messages == .keep, let value = exception.value, !value.isEmpty {
      out += ",\"value\":" + JSONText.quoted(elideValue(value))
    }
    out += ",\"mechanism\":{\"type\":" + JSONText.quoted(exception.mechanism)
    out += ",\"handled\":" + (exception.handled ? "true" : "false") + "}"
    if let stack = exception.stack, !stack.isEmpty {
      out += ",\"stacktrace\":{\"type\":\"raw\",\"raw\":" + JSONText.quoted(elideRaw(stack)) + "}"
    }
    return out + "}"
  }

  /// The first 1025 UTF-16 units. A pair split at the cut becomes U+FFFD,
  /// past the 1024 the engine keeps, so the result is the same.
  static func elideValue(_ value: String) -> String {
    let units = value.utf16
    guard units.count > valueUnitsSent else { return value }
    return String(decoding: Array(units.prefix(valueUnitsSent)), as: UTF16.self)
  }

  /// The first 129 lines (up to and including the 129th `\n`), then the
  /// complete characters of the first 16388 UTF-8 bytes.
  static func elideRaw(_ raw: String) -> String {
    var bytes = Array(raw.utf8)
    var newlines = 0
    for (index, byte) in bytes.enumerated() where byte == UInt8(ascii: "\n") {
      newlines += 1
      if newlines == rawLinesSent {
        bytes.removeSubrange((index + 1)...)
        break
      }
    }
    if bytes.count > rawBytesSent {
      var cut = rawBytesSent
      // Back off to the start of a scalar: never send half a character.
      while cut > 0 && bytes[cut] & 0xC0 == 0x80 { cut -= 1 }
      bytes.removeSubrange(cut...)
    }
    return String(decoding: bytes, as: UTF8.self)
  }
}

extension TugboatConfig.ErrorTracking.Messages {
  var wireValue: String {
    switch self {
    case .keep: return "keep"
    case .drop: return "drop"
    }
  }
}
