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
  /// Running total the collector confirmed.
  public let accepted: Int64
  /// Running total the SDK discarded or gave up on (a full queue, a rejected
  /// batch, or work still unconfirmed when a session's engine was disposed).
  public let dropped: Int64

  public init(pending: Int64, accepted: Int64, dropped: Int64) {
    self.pending = pending
    self.accepted = accepted
    self.dropped = dropped
  }
}
