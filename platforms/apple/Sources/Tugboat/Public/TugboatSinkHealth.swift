/// Counts of pending, accepted and dropped capture deliveries: the fields and
/// meaning of Flutter's `TugboatSinkHealth`. Read it with `Tugboat.health(completion:)`.
///
/// Totals are for the whole process and survive a session ending and a new one
/// starting (a new activation, `Tugboat.restart()`); they restart only with
/// the process.
public struct TugboatSinkHealth: Equatable, Sendable {
  /// Events and frames the sink holds now: queued, waiting for a retry, or in
  /// a request that has not finished.
  public let pending: Int64
  /// Running total of events and frames the sink took in. It counts when the
  /// sink takes an item in, before anything is sent, so it is not a count of
  /// what the collector confirmed.
  public let accepted: Int64
  /// Running total the sink discarded: a full queue, a batch the collector
  /// rejected, and events and frames still queued when a session's engine was
  /// disposed. A request in flight or a lifecycle event not yet delivered at
  /// dispose is not counted.
  public let dropped: Int64

  public init(pending: Int64, accepted: Int64, dropped: Int64) {
    self.pending = pending
    self.accepted = accepted
    self.dropped = dropped
  }
}
