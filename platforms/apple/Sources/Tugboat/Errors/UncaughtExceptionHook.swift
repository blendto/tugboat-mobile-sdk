import Foundation

/// Chains `NSSetUncaughtExceptionHandler`: Tugboat's handler records the
/// exception (`ErrorTracker.recordFatal`), then calls the handler that was
/// installed before it, if any. It never replaces that handler's work and
/// never stops the exception from ending the process. Installed at most once
/// per process and never removed: a handler installed after Tugboat's may
/// chain to it.
enum UncaughtExceptionHook {
  typealias Handler = @convention(c) (NSException) -> Void

  private struct State {
    var installed = false
    var previous: Handler?
    var tracker: ErrorTracker = .shared
  }

  private static let state = Locked(State())

  static let handler: Handler = { exception in
    UncaughtExceptionHook.handle(exception)
  }

  /// Installs the handler once; a second call does nothing. Any thread.
  static func install(tracker: ErrorTracker = .shared) {
    state.withLock { (state: inout State) in
      guard !state.installed else { return }
      let current = NSGetUncaughtExceptionHandler()
      // Never chain to ourselves (an install after `resetForTesting`).
      state.previous = current.flatMap { isOurs($0) ? nil : $0 }
      state.tracker = tracker
      state.installed = true
      NSSetUncaughtExceptionHandler(handler)
    }
  }

  static var isInstalled: Bool {
    state.current.installed
  }

  /// The handler that was installed before Tugboat's.
  static var previous: Handler? {
    state.current.previous
  }

  static func handle(_ exception: NSException) {
    let (tracker, previous) = state.withLock { ($0.tracker, $0.previous) }
    tracker.recordFatal(exception)
    previous?(exception)
  }

  static func isOurs(_ other: Handler) -> Bool {
    unsafeBitCast(other, to: UnsafeRawPointer.self) == unsafeBitCast(handler, to: UnsafeRawPointer.self)
  }

  /// Tests: forgets the install and puts `previous` back as the process's
  /// handler.
  static func resetForTesting(restoring previous: Handler?) {
    state.withLock { $0 = State() }
    NSSetUncaughtExceptionHandler(previous)
  }
}
