import Foundation

/// Decides, without a race, whether a fatal error reached the durable outbox
/// under the session it happened in, or is left to the file written by the
/// handler, so it is sent exactly once.
///
/// The handler `arm`s the gate, posts the error and a flush to the engine,
/// and `await`s at most `timeout`. The outbox writes an events request that
/// holds a fatal `error` event through `write`, under the gate's lock: while
/// armed it is written and the gate settles `written`; once the wait gave up
/// (`abandoned`) it is not written, so the file is the only copy. Requests
/// written while the gate is idle (a later launch sending the file) are
/// written as usual.
final class FatalOutboxGate {
  enum Phase: Equatable {
    case idle
    case armed
    case written
    case abandoned
  }

  private let lock = NSLock()
  private var phase = Phase.idle
  private let landed = DispatchSemaphore(value: 0)

  var current: Phase {
    lock.lock()
    defer { lock.unlock() }
    return phase
  }

  /// Arms the gate for one fatal error; false when one was already handled
  /// in this process (another thread crashing at the same time).
  func arm() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard phase == .idle else { return false }
    phase = .armed
    return true
  }

  /// Waits at most `timeout` seconds for the outbox to write the error; true
  /// when it is on disk there. On false the gate is `abandoned` and the
  /// outbox will not write it.
  func await(timeout: TimeInterval) -> Bool {
    _ = landed.wait(timeout: .now() + timeout)
    lock.lock()
    defer { lock.unlock() }
    if phase == .written { return true }
    phase = .abandoned
    return false
  }

  /// Outbox queue: runs `write` for `unit` unless it holds a fatal error the
  /// handler gave up on; settles the gate when it holds one and was written
  /// (`write` returned true).
  func write(_ unit: OutboxUnit, _ write: () -> Bool) {
    guard Self.holdsFatalError(unit) else {
      _ = write()
      return
    }
    lock.lock()
    defer { lock.unlock() }
    switch phase {
    case .abandoned:
      return
    case .armed:
      if write() {
        phase = .written
        landed.signal()
      }
    case .idle, .written:
      _ = write()
    }
  }

  /// An events request with an `error` event whose payload level is `fatal`.
  static func holdsFatalError(_ unit: OutboxUnit) -> Bool {
    guard unit.lane == "events", case let .json(text) = unit.payload, text.contains("\"fatal\""),
      let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
      let events = object["events"] as? [[String: Any]]
    else { return false }
    return events.contains { event in
      event["eventType"] as? String == "error" && (event["payload"] as? [String: Any])?["level"] as? String == "fatal"
    }
  }
}
