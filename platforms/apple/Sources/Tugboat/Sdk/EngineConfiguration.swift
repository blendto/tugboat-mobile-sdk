/// The `engine.configure` input (stateful-engine.md section 6). Groups the
/// SDK sets explicitly; everything else keeps the engine's Dart defaults.
///
/// - `host`: `HostMetadata`, every field `session_start` needs.
/// - `limits`: the Dart defaults, stated so a changed engine default cannot
///   silently change native sessions.
/// - `gesture`: the SwiftUI adapter's `GestureConfig` in points, so the
///   engine and the adapter's tap check agree.
/// - `capture.answerTimeoutMs`: the C18 deadline for a `capture.result`.
/// - `capture.degradedScale`: `TugboatConfig.degradedCaptureScale`, checked
///   (`CaptureSizing`); the default 0.8 is the engine's own.
/// - `collector.enabled`: the engine owns delivery; the host only performs
///   `http.send`.
/// - `capabilities`: `focusChanges` and `captureDiagnostics` from
///   `TugboatConfig`, and `nativeSceneInventory` with `resampleSettledInventory`
///   when the host has an inventory source (the engine arms the watch only with
///   both). iOS produces no system input facts, so `systemInput` keeps the
///   engine default (off).
/// - `interaction.resultFrames`: only when `TugboatConfig.captureResultFrames`
///   is on, so the configuration is unchanged while it is off.
enum EngineConfiguration {
  static let maxEvents: Int64 = 5000
  static let maxFrames: Int64 = 500
  static let maxScrollSamples: Int64 = 200
  static let captureAnswerTimeoutMs: Int64 = 5000

  /// `hasInventorySource`: the host has a `SceneInventorySource`, so it runs the settled re-sample
  /// (`capabilities.nativeSceneInventory` and `resampleSettledInventory`, both from one switch as
  /// Android does with `emitSceneInventory`).
  static func build(
    config: TugboatConfig, host: HostMetadata, gesture: GestureConfig, hasInventorySource: Bool = false
  ) -> JSONObject {
    var limits = JSONObject()
    limits.set("maxEvents", maxEvents)
    limits.set("maxFrames", maxFrames)
    limits.set("maxScrollSamples", maxScrollSamples)
    var capture = JSONObject()
    capture.set("answerTimeoutMs", captureAnswerTimeoutMs)
    capture.set("degradedScale", CaptureSizing(config: config).degradedScale)
    var collector = JSONObject()
    collector.set("enabled", true)
    var capabilities = JSONObject()
    capabilities.set("focusChanges", config.captureFocusChanges)
    capabilities.set("captureDiagnostics", config.captureDiagnostics)
    // Without a source the host ignores the watch effects; nothing is sent, as before.
    if hasInventorySource {
      capabilities.set("nativeSceneInventory", true)
      capabilities.set("resampleSettledInventory", true)
    }

    var out = JSONObject()
    out.set("host", host.hostJSON)
    out.set("limits", limits)
    out.set("gesture", gesture.engineJSON)
    out.set("capture", capture)
    out.set("collector", collector)
    out.set("capabilities", capabilities)
    if config.captureResultFrames {
      var interaction = JSONObject()
      interaction.set("resultFrames", true)
      out.set("interaction", interaction)
    }
    return out
  }
}
