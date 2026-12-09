#if canImport(UIKit)
import UIKit

extension TugboatRuntime {
  /// The objects one runtime owns, built in dependency order. Closures that
  /// post to the host hold it weakly through `HostRef`, so nothing outlives
  /// `stop` through a cycle.
  struct Parts {
    let host: EngineHost
    let adapter: SwiftUIAdapter
    let lifecycle: AppLifecycleBridge
    let surfaces: SurfaceObserver
    let captures: CaptureCoordinator
    let watcher: SessionEndWatcher
    let session: SessionFlag
    let clock: HostClock
    let locale: LocaleBridge
    let sessionStartAt: HostTime
    let outbox: OutboxParts?
    /// The settled re-sample's watch; nil without an inventory source.
    let scenes: SceneWatcher?

    static func assemble(
      config: TugboatConfig, transport: EngineTransport, initialLocale: LocaleSnapshot,
      inventorySource: SceneInventorySource? = nil
    ) -> Parts {
      let clock = SystemHostClock()
      let frames = FrameHandleTable()
      let hostConfig = HostConfig(
        collectorBaseURL: config.collector.baseURL.absoluteString,
        apiKey: config.collector.apiKey,
        appVersion: config.app.version,
        appBuild: config.app.buildNumber,
        appId: config.app.appId,
        sdkVersion: HostConfig.sdkVersion(configured: config.sdkVersion)
      )
      let executor = HTTPExecutor(config: hostConfig, frameBytes: { frames.get($0) })
      let outbox = config.durableOutbox ? Tugboat.outbox.map { OutboxParts(outbox: $0, config: config, host: hostConfig) } : nil
      let watcher = SessionEndWatcher(delegate: outbox?.sender(delegate: executor, frames: frames) ?? executor)
      let ref = HostRef()
      let reporter = SurfaceReporter { input in
        HostLog.debug("surface \(input)")
        ref.host?.post(type: SurfaceReporter.factType, inputJSON: input, at: clock.now())
      }
      let sizing = CaptureSizing(config: config)
      if !sizing.problems.isEmpty { HostLog.warning(sizing.problems.joined(separator: "; ")) }
      let captures = CaptureCoordinator(
        window: { KeyWindow.current() },
        masks: { Parts.frameMasks(reporter, level: config.maskLevel) },
        capturer: RuntimeWindowCapturer(),
        frames: frames,
        answer: { answer in
          if case let .captured(requestId, frame, boundary, _) = answer {
            HostLog.debug(
              "capture.result \(requestId) \(frame.width)x\(frame.height) px boundaryRect \(boundary.map { "\($0)" } ?? "none") pt")
          }
          ref.host?.post(
            type: HostMessages.captureResult, inputJSON: CaptureResultJSON.encode(answer), at: clock.now(),
            frameHandles: answer.frameHandles)
        },
        captured: inventorySource == nil ? nil : { trigger in ref.scenes?.onCapturedFrame(trigger: trigger) },
        sizing: sizing
      )
      let scenes = inventorySource.map { source in
        SceneWatcher(source: source, ticker: DisplayLinkTicker(), clock: clock) { type, input in
          ref.host?.post(type: type, inputJSON: input, at: clock.now())
        }
      }
      ref.scenes = scenes
      let host = EngineHost.start(
        transport: transport, frames: frames, http: watcher, captures: captures, scenes: scenes ?? NoSceneWatch())
      ref.host = host
      let adapter = SwiftUIAdapter(
        sink: host, hostClock: clock, gesture: .uiKitDefault,
        trackHostingControllers: config.trackHostingControllers,
        accessibilityIdentity: config.swiftUIAccessibilityIdentity)
      let session = SessionFlag()
      let startAt = clock.now()
      let locale = LocaleBridge(initial: initialLocale) { input in
        ref.host?.post(type: SessionMessages.localeSet, inputJSON: input, at: clock.now())
      }
      let flushOutbox = outbox?.outbox
      let backgroundTasks = TugboatRuntime.backgroundTasks
      let lifecycle = AppLifecycleBridge { state in
        ref.host?.post(type: SessionMessages.appLifecycle, inputJSON: SessionMessages.appLifecycleInput(state), at: clock.now())
        // With the outbox on, deliver (and so write) what the engine holds
        // now (W11 design section 3), under a background task that ends
        // once the flush's outbox writes have landed, so the process is not
        // suspended first.
        if let flushOutbox = flushOutbox, state == AppLifecycleBridge.paused, let host = ref.host {
          BackgroundFlush.run(tasks: backgroundTasks) { done in
            host.post(type: HostMessages.transportFlush, inputJSON: "{}", at: clock.now())
            host.afterPosted { flushOutbox.afterWrites(done) }
          }
        }
        // The engine ends the session on `detached`.
        if state == AppLifecycleBridge.detached { session.isLive = false }
      }
      return Parts(
        host: host, adapter: adapter, lifecycle: lifecycle, surfaces: SurfaceObserver(reporter: reporter),
        captures: captures, watcher: watcher, session: session, clock: clock, locale: locale,
        sessionStartAt: startAt, outbox: outbox, scenes: scenes)
    }

    /// One capture's mask supplier: the adapter's mask walk, the current
    /// `.tugboatScreen` for the structure, and the drawn size as `surface`.
    private static func frameMasks(_ reporter: SurfaceReporter, level: TugboatConfig.MaskLevel) -> FrameMasks {
      FrameMasks(
        compute: { WindowMasks.compute($0, level: level) },
        screen: {
          ScreenTracker.shared.settle()
          return ScreenTracker.shared.visibleTop?.name
        },
        onGeometry: { reporter.observe($0.boundaryRect) }
      )
    }
  }

  /// The durable outbox for one session (`TugboatConfig.durableOutbox`):
  /// the engine's requests go through an `OutboxSender`, and the drainer
  /// replays orphans with its own executor while the session runs.
  struct OutboxParts {
    let outbox: Outbox
    let context: OutboxContext
    let host: HostConfig

    init(outbox: Outbox, config: TugboatConfig, host: HostConfig) {
      self.outbox = outbox
      self.context = OutboxContext(host: host, bounds: OutboxPolicy.bounds(config))
      self.host = host
    }

    func sender(delegate: HTTPSender, frames: FrameHandleTable) -> HTTPSender {
      OutboxSender(delegate: delegate, outbox: outbox, context: context, frameBytes: { frames.get($0) })
    }

    /// After `session.start` is posted.
    func startReplay() {
      let outbox = self.outbox
      outbox.startReplay(
        sender: HTTPExecutor(config: host, frameBytes: { outbox.replayFrame($0) }), context: context)
    }
  }

  /// The host as the parts' closures see it.
  final class HostRef {
    weak var host: EngineHost?
    weak var scenes: SceneWatcher?
  }

  /// Whether the session can still post `session_end`. Main thread only.
  final class SessionFlag {
    var isLive = true
  }
}
#endif
