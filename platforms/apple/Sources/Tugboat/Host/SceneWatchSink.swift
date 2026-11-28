/// Performs the engine's `scene.watch` and `scene.sample` effects
/// (stateful-engine.md section 4.3.2). Called on the engine queue; both must
/// return at once.
protocol SceneWatchSink: AnyObject {
  /// `scene.watch {armed}`: report drawn frames (`scene.frame`) while armed.
  func onSceneWatch(armed: Bool)

  /// `scene.sample`: answer with the visible route's inventory
  /// (`scene.inventory {resample: true}`), or with nothing.
  func onSceneSample()
}

/// The sink of a host without an inventory source: both effects are ignored.
final class NoSceneWatch: SceneWatchSink {
  func onSceneWatch(armed: Bool) {}
  func onSceneSample() {}
}

/// Why the host asks a `SceneInventorySource` for an inventory.
@_spi(TugboatAdapters)
public enum SceneInventoryRequest: Equatable {
  /// A capture completed: the first inventory of that frame (`scene_inventory.trigger`
  /// is `trigger`: `initial`, `resume`, `route`, `tap`, `gesture`, `scroll` or `manual`).
  /// The engine arms its settled re-sample watch when one arrives, so a source
  /// that never answers this never gets a `resample` request.
  case capturedFrame(trigger: String)
  /// The engine's `scene.sample`: the visible route's inventory now, answered
  /// as `resample`. Late or unasked answers are dropped by the engine.
  case resample
}

/// Where a host's scene inventory comes from. Installing one turns on the
/// engine's settled re-sample (`capabilities.nativeSceneInventory` and
/// `capabilities.resampleSettledInventory`) and the watch that runs it: the
/// host sends the source's inventory after each captured frame (as Android
/// does) and answers the engine's `scene.sample` with it. SPI, for adapters in
/// this repository (`@_spi(TugboatAdapters) import Tugboat`). Both members run
/// on the main thread.
@_spi(TugboatAdapters)
public protocol SceneInventorySource: AnyObject {
  /// The `input` object of a `scene.inventory` for the visible route, for
  /// `request`, or nil when there is nothing to send now. The host marks it
  /// (`trigger` for a captured frame, `resample` for a sample) and posts it.
  ///
  /// A source that cannot produce it on the main thread (React Native asks
  /// JavaScript) returns nil, starts the work, and later posts the result with
  /// `TugboatAdapters.sendSceneInventory(_:resample:)`.
  func sampleInventory(for request: SceneInventoryRequest) -> String?

  /// A cheap value that changes whenever the sampled window drew something
  /// new; equal values mean nothing changed. The watcher reports a frame only
  /// when it changed, so an idle screen posts nothing (the engine then sees a
  /// quiet window and stops asking for samples). iOS has no public draw
  /// callback, so the source has to know: a React Native source can count
  /// Fabric mount transactions, a UIKit walker can keep a tree signature. It
  /// must also change while the screen is still moving (an animation or scroll
  /// deceleration in the render server), or the window looks quiet too early.
  var drawToken: UInt64 { get }
}
