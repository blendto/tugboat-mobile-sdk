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

/// Where a host's scene inventory comes from. Its presence turns on
/// `capabilities.resampleSettledInventory`. Both members run on the main
/// thread.
protocol SceneInventorySource: AnyObject {
  /// The `input` object of a `scene.inventory` for the visible route, or nil
  /// when there is nothing to list. The watcher marks it `resample`.
  func sampleInventory() -> String?

  /// A cheap value that changes whenever the sampled window drew something
  /// new, or nil when the source cannot tell. A display link ticks on every
  /// vsync whether or not anything was drawn; without a token each tick counts
  /// as a drawn frame, so the page never looks quiet.
  var drawToken: UInt64? { get }
}

extension SceneInventorySource {
  var drawToken: UInt64? { nil }
}
