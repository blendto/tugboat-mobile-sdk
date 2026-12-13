/// One fact the SwiftUI adapter observed: an engine message `type`, its
/// `input` object, and the time the fact happened (not when it is posted).
struct AdapterFact: Equatable {
  let type: String
  let input: JSONObject
  let at: HostTime

  var message: EngineMessage {
    EngineMessage(type: type, inputJSON: input.json, at: at)
  }
}

/// The engine message types the adapter produces (stateful-engine.md
/// sections 8.1 and 9.1).
enum FactTypes {
  static let pointer = "input.pointer"
  static let scroll = "scroll"
  static let focus = "focus"
  static let navigation = "navigation"
}

/// Where per-frame batches go: `EngineHost.postBatch` in the SDK.
protocol FactSink: AnyObject {
  func postBatch(_ messages: [EngineMessage])
}

extension EngineHost: FactSink {}

extension Array where Element == AdapterFact {
  /// One `session_start` per session (stateful-engine.md 8.1): every seed
  /// but the last, the end of the visible chain, registers its navigator's
  /// stack silently and takes no frame.
  func silencingAllButLast() -> [AdapterFact] {
    enumerated().map { index, seed in
      guard index < count - 1 else { return seed }
      var input = seed.input
      input.remove("captureFrame")
      input.set("silent", true)
      return AdapterFact(type: seed.type, input: input, at: seed.at)
    }
  }
}
