import Foundation

/// Records errors as `evidence.error` into the running session, only while
/// `TugboatConfig.errorTracking` is set: handled ones
/// from `Tugboat.captureException` and, with `autocapture`, uncaught
/// `NSException`s (fatal, written to disk before the process dies, sent on a
/// later launch). Any thread; nothing here throws, and recording never
/// changes whether the app crashes.
final class ErrorTracker: @unchecked Sendable {
  static let shared = ErrorTracker(channel: .shared, store: FatalErrorStore.shared)

  /// How long the uncaught-exception handler waits for the durable outbox.
  static let fatalDeliveryTimeout: TimeInterval = 1.0

  private struct Settings {
    /// `TugboatConfig.errorTracking` is set: without it nothing is recorded.
    var enabled = false
    var messages = TugboatConfig.ErrorTracking.Messages.keep
    var autocapture = false
    /// `ErrorTracking.buildId`, not blank; nil: the host's (`buildId()`).
    var buildId: String?
  }

  private let settings = Locked(Settings())
  /// Sends pending fatal errors one session at a time, so none goes twice.
  private let pendingQueue = DispatchQueue(label: "tugboat.errors", qos: .utility)
  private let channel: EvidenceChannel
  let store: FatalErrorStore?
  private let buildId: () -> String?
  private let wallMs: () -> Int64

  init(
    channel: EvidenceChannel, store: FatalErrorStore?, buildId: @escaping () -> String? = { BuildId.main },
    wallMs: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
  ) {
    self.channel = channel
    self.store = store
    self.buildId = buildId
    self.wallMs = wallMs
  }

  /// Applies a configuration (`Tugboat.start`); nil turns error tracking off
  /// (nothing is recorded). Installs the uncaught exception hook once per
  /// process when `autocapture` is on. A later configuration with
  /// `autocapture` off leaves the hook installed and recording nothing.
  func configure(_ tracking: TugboatConfig.ErrorTracking?, installHook: Bool = true) {
    settings.withLock {
      $0.enabled = tracking != nil
      $0.messages = tracking?.messages ?? .keep
      $0.autocapture = tracking?.autocapture ?? false
      $0.buildId = tracking?.buildId.flatMap {
        $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
      }
    }
    guard let tracking = tracking else { return }
    _ = buildId()  // Read the build id now, not in a crashing handler.
    if tracking.autocapture && installHook {
      UncaughtExceptionHook.install(tracker: self)
    }
  }

  var autocapture: Bool {
    settings.current.autocapture
  }

  /// `ErrorTracking.buildId` when set, else the main executable's UUID.
  private var configuredBuildId: String? {
    settings.current.buildId ?? buildId()
  }

  /// Whether `TugboatConfig.errorTracking` is set.
  var enabled: Bool {
    settings.current.enabled
  }

  // MARK: - Handled errors

  /// A handled error (`manual`, level `error`), with `stack` (the caller's
  /// `Thread.callStackSymbols`).
  func capture(_ error: Error, properties: [String: Any]?, stack: [String]) {
    guard enabled else { return }
    let at = channel.now()
    guard let generation = channel.admit() else { return }
    let exceptions = ErrorExceptions.entries(
      error, mechanism: ErrorMessages.Mechanism.manual, handled: true, stack: ErrorExceptions.raw(stack))
    submit(exceptions, level: .error, properties: properties, at: at, generation: generation)
  }

  /// A handled `NSException`; its own `callStackSymbols` when it was raised,
  /// else `stack`.
  func capture(_ exception: NSException, properties: [String: Any]?, stack: [String]) {
    guard enabled else { return }
    let at = channel.now()
    guard let generation = channel.admit() else { return }
    let symbols = exception.callStackSymbols.isEmpty ? stack : exception.callStackSymbols
    let exceptions = ErrorExceptions.entries(
      exception, mechanism: ErrorMessages.Mechanism.manual, handled: true, stack: ErrorExceptions.raw(symbols))
    submit(exceptions, level: .error, properties: properties, at: at, generation: generation)
  }

  /// An error a host adapter built from its parts (React Native's JavaScript
  /// errors), the thrown one first. `fatal`: the error ends the process; with
  /// `autocapture` on it takes the uncaught-exception path (on disk first,
  /// then the durable outbox) before this returns, else it is recorded as a
  /// `fatal` event in the session. `buildId` nil or blank is the host's.
  func capture(
    parts exceptions: [ErrorMessages.Exception], fatal: Bool, buildId: String?, properties: [String: Any]?
  ) {
    guard enabled, !exceptions.isEmpty else { return }
    let override = buildId.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    if fatal, recordFatal(exceptions: exceptions, buildId: override) != .notRecorded { return }
    let at = channel.now()
    guard let generation = channel.admit() else { return }
    submit(
      exceptions, level: fatal ? .fatal : .error, properties: properties, at: at, generation: generation,
      buildId: override)
  }

  private func submit(
    _ exceptions: [ErrorMessages.Exception], level: ErrorMessages.Level, properties: [String: Any]?, at: HostTime,
    generation: Int, buildId override: String? = nil
  ) {
    let input = ErrorMessages.input(
      level: level, messages: settings.current.messages, exceptions: exceptions, buildId: override ?? configuredBuildId,
      properties: properties)
    channel.submit(type: ErrorMessages.type, inputJSON: input, at: at, generation: generation)
  }

  // MARK: - Fatal errors

  /// An uncaught `NSException` (`nsexception`, level `fatal`, unhandled), on
  /// the thread about to die, which may be the main one. With a session
  /// open: the error is written to disk synchronously, then, with a durable
  /// outbox, posted to the session's engine and flushed, waiting at most
  /// `fatalDeliveryTimeout`. Once the outbox holds it (it is replayed under
  /// the session it happened in) the file is deleted; otherwise the file is
  /// sent into the next session that starts. Returns the file's id when one
  /// is left on disk.
  @discardableResult
  func recordFatal(_ exception: NSException) -> String? {
    guard autocapture else { return nil }
    if let filter = uncaughtFilter.current, filter(exception) { return nil }
    let exceptions = ErrorExceptions.entries(
      exception, mechanism: ErrorMessages.Mechanism.nsexception, handled: false,
      stack: ErrorExceptions.raw(exception.callStackSymbols))
    if case .kept(let id) = recordFatal(exceptions: exceptions, buildId: nil) { return id }
    return nil
  }

  /// What `recordFatal(exceptions:buildId:)` did.
  enum FatalOutcome: Equatable {
    /// No session took it, or `autocapture` is off.
    case notRecorded
    /// The durable outbox holds it.
    case delivered
    /// It is on disk under this id, sent on a later launch.
    case kept(String)
    /// It could be neither delivered nor written.
    case lost
  }

  /// The fatal path shared by uncaught `NSException`s and host adapters.
  func recordFatal(exceptions: [ErrorMessages.Exception], buildId override: String?) -> FatalOutcome {
    guard autocapture, let session = channel.admitFatal() else { return .notRecorded }
    let at = channel.now()
    let input = ErrorMessages.input(
      level: .fatal, messages: settings.current.messages, exceptions: exceptions, buildId: override ?? configuredBuildId,
      properties: nil)
    let id = UUID().uuidString.lowercased()
    let written =
      store?.write(.init(id: id, sessionId: session.sessionId, wallMs: wallMs(), inputJSON: input)) ?? false
    if let deliver = session.deliver, deliver(input, at) {
      if written { store?.delete(id: id) }
      return .delivered
    }
    return written ? .kept(id) : .lost
  }

  /// An uncaught `NSException` it returns true for is passed on unrecorded
  /// (`TugboatAdapters.setUncaughtExceptionFilter`).
  let uncaughtFilter = Locked<((NSException) -> Bool)?>(nil)

  /// Sends the fatal errors earlier launches left on disk into the session
  /// that just opened, and deletes each once it is admitted. They carry this
  /// session's id and time: the session they happened in ended with the
  /// process. Runs in the background; any thread.
  func sendPendingFatalErrors() {
    guard let store = store else { return }
    pendingQueue.async { [channel] in
      for pending in store.pending() {
        guard let generation = channel.admit() else { return }
        HostLog.debug("sending a fatal error from an earlier launch (session \(pending.sessionId ?? "unknown"))")
        channel.submit(type: ErrorMessages.type, inputJSON: pending.inputJSON, at: channel.now(), generation: generation)
        store.delete(id: pending.id)
      }
    }
  }
}
