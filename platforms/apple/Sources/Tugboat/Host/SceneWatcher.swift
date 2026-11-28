import Foundation

/// Calls `onTick` once per display refresh between `start` and `stop`.
/// Main thread only. `DisplayLinkTicker` is the UIKit one.
protocol FrameTicker: AnyObject {
  var onTick: (() -> Void)? { get set }
  func start()
  func stop()
}

/// Runs the engine's settled re-sample for a host with a `SceneInventorySource`
/// (the Android `ViewsAdapter` watch, mirrored). After each captured frame it
/// sends the source's inventory, which is what arms the engine's watch. While
/// the watch is armed it reports `scene.frame` for drawn frames, at most one
/// per `intervalUs`, and it answers `scene.sample` with the source's inventory.
/// Disarmed, the frame ticker is stopped and nothing runs. Armed (the engine
/// keeps the watch for the whole route visit), the ticker wakes the main thread
/// about 10 times a second (a token read each), and a frame is posted only when
/// the source's `drawToken` changed, so an idle armed screen posts nothing.
final class SceneWatcher: SceneWatchSink {
  /// At most one `scene.frame` per this long. The engine's shortest window is 400 ms, so it needs
  /// no more than about one per 100 ms; the limit sits under the ticker's period (about 100 ms, with
  /// jitter) so a tick 99 ms after the last report is not held to the next one.
  static let frameIntervalUs: Int64 = 80_000

  private let source: SceneInventorySource
  private let ticker: FrameTicker
  private let clock: HostClock
  private let intervalUs: Int64
  private let main: (@escaping () -> Void) -> Void
  private let post: (_ type: String, _ inputJSON: String) -> Void

  /// True while the engine's watch is armed; any thread reads it.
  private let armedState = Locked(false)

  // Main thread only.
  private var ticking = false
  private var lastReportUs: Int64?
  private var lastDrawToken: UInt64?
  private var stopped = false

  /// Tick callbacks received, before the throttle; a seam for tests.
  private(set) var tickCount = 0

  init(
    source: SceneInventorySource,
    ticker: FrameTicker,
    clock: HostClock = SystemHostClock(),
    intervalUs: Int64 = SceneWatcher.frameIntervalUs,
    main: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
    post: @escaping (_ type: String, _ inputJSON: String) -> Void
  ) {
    self.source = source
    self.ticker = ticker
    self.clock = clock
    self.intervalUs = intervalUs
    self.main = main
    self.post = post
    ticker.onTick = { [weak self] in self?.onTick() }
  }

  deinit {
    ticker.stop()
  }

  var isArmed: Bool { armedState.current }

  func onSceneWatch(armed: Bool) {
    armedState.withLock { $0 = armed }
    main { [self] in
      if armedState.current && !stopped {
        startTicking()
      } else {
        stopTicking()
      }
    }
  }

  func onSceneSample() {
    main { [self] in
      guard armedState.current, !stopped, let input = source.sampleInventory(for: .resample),
        let marked = SceneWatcher.markedResample(input)
      else { return }
      post(HostMessages.sceneInventory, marked)
    }
  }

  /// A capture completed (any thread): the source's inventory for that frame,
  /// labelled `trigger`, goes to the engine, which arms the watch on the first.
  func onCapturedFrame(trigger: String) {
    main { [self] in
      guard !stopped, let input = source.sampleInventory(for: .capturedFrame(trigger: trigger)),
        let marked = SceneWatcher.markedInitial(input, trigger: trigger)
      else { return }
      post(HostMessages.sceneInventory, marked)
    }
  }

  /// Ends the watch with the session. Main thread.
  func stop() {
    stopped = true
    armedState.withLock { $0 = false }
    stopTicking()
  }

  private func startTicking() {
    guard !ticking else { return }
    ticking = true
    lastDrawToken = source.drawToken
    ticker.start()
  }

  private func stopTicking() {
    guard ticking else { return }
    ticking = false
    lastReportUs = nil
    ticker.stop()
  }

  /// One display refresh of the watched window.
  private func onTick() {
    tickCount += 1
    guard ticking, armedState.current else { return }
    let token = source.drawToken
    guard token != lastDrawToken else { return }
    let now = clock.now().monoUs
    if let last = lastReportUs, now - last < intervalUs { return }
    // The token is taken only when the frame goes out, so a draw inside the
    // throttle window is reported by the next tick instead of being swallowed.
    lastDrawToken = token
    lastReportUs = now
    post(HostMessages.sceneFrame, "{}")
  }

  /// `input` with `"resample": true` and no `trigger` (the engine labels a
  /// re-sample itself); nil when it is not a JSON object.
  static func markedResample(_ input: String) -> String? {
    rewrite(input) { object in
      object["resample"] = true
      object.removeValue(forKey: "trigger")
    }
  }

  /// `input` as the first inventory of a captured frame: not a re-sample, and
  /// labelled `trigger` unless the source already gave one; nil when it is not
  /// a JSON object.
  static func markedInitial(_ input: String, trigger: String?) -> String? {
    rewrite(input) { object in
      object.removeValue(forKey: "resample")
      if let trigger, object["trigger"] == nil { object["trigger"] = trigger }
    }
  }

  private static func rewrite(_ input: String, _ change: (inout [String: Any]) -> Void) -> String? {
    guard var object = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] else {
      HostLog.warning("scene inventory dropped: the inventory source did not return a JSON object")
      return nil
    }
    change(&object)
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
    return String(decoding: data, as: UTF8.self)
  }
}
