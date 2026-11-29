import Foundation

/// Sink counters for the whole process, across engine handles, as Dart's
/// `TugboatSinkLedger`.
///
/// Every `EngineHost` owns one engine handle, and a handle's counters die with
/// it. Each activation builds a new host, and a stopped one can still be
/// draining its last `session_end` post, so health that read only the current
/// host would fall back to zero at every activation and hide what a stopped
/// host lost. A host registers here, reports the counts it reads, and when it
/// shuts down its final `accepted` and `dropped` fold into the settled totals
/// (`pending` is zero then: the engine discards or reports what it still
/// held). Thread-safe; hosts call it from their engine queues.
final class SinkLedger {
  /// The process-wide ledger every host reports to unless a test passes its own.
  static let process = SinkLedger()

  private struct State {
    var settledAccepted: Int64 = 0
    var settledDropped: Int64 = 0
    var live: [ObjectIdentifier: (host: EngineHost, health: SinkHealth)] = [:]
  }

  private let state = Locked(State())

  func register(_ host: EngineHost) {
    state.withLock { $0.live[ObjectIdentifier(host)] = (host, SinkHealth(pending: 0, accepted: 0, dropped: 0)) }
  }

  /// The latest counts `host`'s engine reported. A host that already retired is ignored.
  func update(_ host: EngineHost, _ health: SinkHealth) {
    state.withLock { state in
      let key = ObjectIdentifier(host)
      if state.live[key] != nil { state.live[key] = (host, health) }
    }
  }

  /// `host` is gone: its `last` counts (else the latest it reported) become
  /// settled totals and it holds nothing.
  func retire(_ host: EngineHost, last: SinkHealth?) {
    state.withLock { state in
      guard let known = state.live.removeValue(forKey: ObjectIdentifier(host)) else { return }
      let final = last ?? known.health
      state.settledAccepted += final.accepted
      state.settledDropped += final.dropped
    }
  }

  /// Settled totals plus every live host's latest known counts.
  func total() -> SinkHealth {
    state.withLock { state in
      var total = SinkHealth(pending: 0, accepted: state.settledAccepted, dropped: state.settledDropped)
      for entry in state.live.values {
        total = SinkHealth(
          pending: total.pending + entry.health.pending,
          accepted: total.accepted + entry.health.accepted,
          dropped: total.dropped + entry.health.dropped)
      }
      return total
    }
  }

  /// Asks every live host's engine for its counts, then calls `completion`
  /// once with `total()`: on the last engine queue to answer, or on the
  /// calling thread when no host runs.
  func read(_ completion: @escaping (SinkHealth) -> Void) {
    let hosts = state.withLock { $0.live.values.map { $0.host } }
    guard !hosts.isEmpty else {
      completion(total())
      return
    }
    let remaining = Locked(hosts.count)
    for host in hosts {
      host.readSinkHealth { [self] _ in
        let last = remaining.withLock { remaining -> Bool in
          remaining -= 1
          return remaining == 0
        }
        if last { completion(total()) }
      }
    }
  }

  /// Forgets everything; tests only.
  func resetForTests() {
    state.withLock { $0 = State() }
  }
}
