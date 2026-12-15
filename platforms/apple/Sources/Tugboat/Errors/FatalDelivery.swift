import Foundation

/// Puts a fatal error into the durable outbox under the session it happened
/// in, from the thread about to die: the error and a `transport.flush` go to
/// the engine queue, the flush's events request is written by the outbox
/// queue, and the caller waits on neither the main queue nor a lock either
/// of them holds, at most `ErrorTracker.fatalDeliveryTimeout`. A crash on the
/// engine or outbox queue itself just times out.
struct FatalDelivery {
  let host: EvidenceSink & FlushingSink
  let outbox: Outbox
  let clock: HostClock
  var timeout: TimeInterval = ErrorTracker.fatalDeliveryTimeout

  /// True when the outbox wrote the error; false leaves it to its file.
  func deliver(inputJSON: String, at: HostTime) -> Bool {
    guard host.isRunning, outbox.fatalGate.arm() else { return false }
    host.postEvidence(type: ErrorMessages.type, inputJSON: inputJSON, at: at)
    host.flush(at: clock.now())
    return outbox.fatalGate.await(timeout: timeout)
  }
}

/// A sink that can be asked to send what it holds now.
protocol FlushingSink: AnyObject {
  func flush(at: HostTime)
}

extension EngineHost: FlushingSink {
  func flush(at: HostTime) {
    post(type: HostMessages.transportFlush, inputJSON: "{}", at: at)
  }
}
