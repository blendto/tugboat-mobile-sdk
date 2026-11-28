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

/// Where a host's scene inventory comes from. Installing one turns on the
/// engine's settled re-sample (`capabilities.nativeSceneInventory` and
/// `capabilities.resampleSettledInventory`) and the watch that runs it. SPI,
/// for adapters in this repository (`@_spi(TugboatAdapters) import Tugboat`).
/// Both members run on the main thread.
@_spi(TugboatAdapters)
public protocol SceneInventorySource: AnyObject {
  /// The `input` object of a `scene.inventory` for the visible route, or nil
  /// when there is nothing to list. The watcher marks it `resample`.
  func sampleInventory() -> String?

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
