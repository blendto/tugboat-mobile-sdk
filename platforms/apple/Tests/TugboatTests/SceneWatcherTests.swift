import Foundation
import TugboatSessionEngine
import XCTest

@_spi(TugboatAdapters) @testable import Tugboat

/// The settled re-sample's host half: `SceneWatcher` (frames while armed,
/// throttled; a sample answer) and the effects that drive it.
final class SceneWatcherTests: XCTestCase {
  private final class FakeTicker: FrameTicker {
    var onTick: (() -> Void)?
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var running = false

    func start() {
      starts += 1
      running = true
    }

    func stop() {
      stops += 1
      running = false
    }

    /// One display refresh, delivered only while running (an invalidated link does not tick).
    func tick() {
      if running { onTick?() }
    }
  }

  private final class FakeSource: SceneInventorySource {
    var inventory: String? = "{\"routeKey\":\"/home\",\"elements\":[]}"
    var token: UInt64 = 0
    private(set) var requests: [SceneInventoryRequest] = []
    /// Samples requested for a re-sample.
    var samples: Int { requests.filter { $0 == .resample }.count }

    func sampleInventory(for request: SceneInventoryRequest) -> String? {
      requests.append(request)
      return inventory
    }

    var drawToken: UInt64 { token }
  }

  private final class FakeClock: HostClock {
    var monoUs: Int64 = 1_000_000

    func now() -> HostTime {
      HostTime(monoUs: monoUs, wallUs: monoUs)
    }
  }

  private let ticker = FakeTicker()
  private let source = FakeSource()
  private let clock = FakeClock()
  private var posts: [(type: String, input: String)] = []

  /// The main-thread hop runs inline, so the tests are deterministic.
  private func makeWatcher() -> SceneWatcher {
    SceneWatcher(source: source, ticker: ticker, clock: clock, main: { $0() }) { [unowned self] type, input in
      self.posts.append((type, input))
    }
  }

  func testNoFramesAreReportedBeforeTheWatchIsArmed() {
    let watcher = makeWatcher()
    ticker.tick()
    XCTAssertEqual(ticker.starts, 0)
    XCTAssertTrue(posts.isEmpty)
    XCTAssertFalse(watcher.isArmed)
  }

  func testArmingStartsTheTickerAndReportsAFrame() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    XCTAssertEqual(ticker.starts, 1)
    source.token += 1
    ticker.tick()
    XCTAssertEqual(posts.map { $0.type }, ["scene.frame"])
    XCTAssertEqual(posts.first?.input, "{}")
  }

  func testFramesAreThrottledToAboutOnePerHundredMilliseconds() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    // 60 Hz for 250 ms: ticks at 0, 16, 32, ... ms.
    for index in 0..<16 {
      clock.monoUs = 1_000_000 + Int64(index) * 16_667
      source.token += 1
      ticker.tick()
    }
    XCTAssertEqual(watcher.tickCount, 16)
    // Reports at 0 ms, then at the first tick 80 ms or more later (83.3 ms), then at 166.7 ms and 250 ms.
    XCTAssertEqual(posts.count, 4)
    clock.monoUs += 100_000
    source.token += 1
    ticker.tick()
    XCTAssertEqual(posts.count, 5)
  }

  func testATickJitteringJustUnderTheLinkPeriodIsNotHeldBack() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    // The link ticks about every 100 ms; one that arrives at 95 ms must not wait for the next.
    for index in 0..<5 {
      clock.monoUs = 1_000_000 + Int64(index) * 95_000
      source.token += 1
      ticker.tick()
    }
    XCTAssertEqual(posts.count, 5)
  }

  func testArmingTwiceKeepsOneTicker() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    watcher.onSceneWatch(armed: true)
    XCTAssertEqual(ticker.starts, 1)
  }

  func testDisarmingStopsTheTickerSoAnIdleScreenGoesQuiet() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    source.token += 1
    ticker.tick()
    watcher.onSceneWatch(armed: false)
    XCTAssertEqual(ticker.stops, 1)
    XCTAssertFalse(ticker.running)
    clock.monoUs += 1_000_000
    source.token += 1
    ticker.tick()
    ticker.onTick?()  // a tick already in flight is ignored too
    XCTAssertEqual(posts.count, 1)
    XCTAssertFalse(watcher.isArmed)
  }

  func testRearmingAfterADisarmReportsAtOnce() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    source.token += 1
    ticker.tick()
    watcher.onSceneWatch(armed: false)
    watcher.onSceneWatch(armed: true)
    source.token += 1
    ticker.tick()
    XCTAssertEqual(ticker.starts, 2)
    XCTAssertEqual(posts.count, 2)
  }

  func testATickWithoutANewDrawIsNotAFrame() {
    source.token = 1
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    clock.monoUs += 200_000
    ticker.tick()
    XCTAssertTrue(posts.isEmpty, "nothing drew since the watch was armed")
    source.token = 2
    clock.monoUs += 200_000
    ticker.tick()
    XCTAssertEqual(posts.count, 1)
    clock.monoUs += 200_000
    ticker.tick()
    XCTAssertEqual(posts.count, 1, "the same draw is not reported twice")
  }

  func testAnIdleScreenPostsNoFrames() {
    source.token = 7
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    for _ in 0..<100 {
      clock.monoUs += 100_000
      ticker.tick()
    }
    XCTAssertEqual(watcher.tickCount, 100)
    XCTAssertTrue(posts.isEmpty, "an unchanged drawToken is not a drawn frame")
  }

  func testADrawInsideTheThrottleWindowIsReportedByTheNextTick() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    source.token += 1
    ticker.tick()
    XCTAssertEqual(posts.count, 1)
    source.token += 1
    clock.monoUs += 50_000
    ticker.tick()
    XCTAssertEqual(posts.count, 1, "throttled")
    clock.monoUs += 50_000
    ticker.tick()
    XCTAssertEqual(posts.count, 2, "the draw was not lost")
    clock.monoUs += 100_000
    ticker.tick()
    XCTAssertEqual(posts.count, 2, "and is reported once")
  }

  func testAnAdapterInstallsAndRemovesTheSourceThroughTheSPI() {
    let before = TugboatRuntime.sceneInventorySource
    defer { TugboatRuntime.sceneInventorySource = before }
    TugboatAdapters.setSceneInventorySource(source)
    XCTAssertTrue(TugboatRuntime.sceneInventorySource === source)
    TugboatAdapters.setSceneInventorySource(nil)
    XCTAssertNil(TugboatRuntime.sceneInventorySource)
    // From a background thread the change still lands, in call order.
    let done = expectation(description: "installed")
    DispatchQueue.global().async {
      TugboatAdapters.setSceneInventorySource(self.source)
      DispatchQueue.main.async { done.fulfill() }
    }
    wait(for: [done], timeout: 5)
    XCTAssertTrue(TugboatRuntime.sceneInventorySource === source)
  }

  func testDroppingTheWatcherStopsTheTicker() {
    var watcher: SceneWatcher? = makeWatcher()
    watcher?.onSceneWatch(armed: true)
    XCTAssertTrue(ticker.running)
    watcher = nil
    XCTAssertFalse(ticker.running)
  }

  /// The host half end to end against the real engine, configured as the SDK
  /// configures it for a host with an inventory source: the watch arms, a
  /// drawn frame opens a window, the quiet window asks for a sample, and
  /// `SceneWatcher`'s answer is accepted and recorded.
  func testASourceArmsTheRealEnginesWatchAndItsSampleIsRecorded() throws {
    let app = TugboatConfig.App(
      name: "Sample", version: "1.2", buildNumber: "7", appId: "com.example", installationId: "i-1")
    let device = DeviceSnapshot(
      id: "v-1", model: "iPhone", osVersion: "17.5", screenWidth: 390, screenHeight: 844, scale: 3,
      locale: LocaleSnapshot(language: "pt", country: "BR", script: "Latn"), timezone: "GMT-3")
    let config = TugboatConfig(
      collector: .init(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:3000")), apiKey: "k"), app: app)
    let metadata = HostMetadata(app: app, device: device)

    let bridge = try XCTUnwrap(EngineBridge.open())
    defer { bridge.close() }
    func submit(_ type: String, _ input: String, atUs: Int64? = nil) throws -> (response: EngineResponse, effects: [Effect]) {
      let at = atUs.map { HostTime(monoUs: $0, wallUs: 1_781_827_200_000_000 + $0) }
      let response = bridge.submit(Data(EngineMessage(type: type, inputJSON: input, at: at).json.utf8))
      XCTAssertEqual(response.status, TB_SESSION_OK, "\(type): \(response.text)")
      return (response, try EffectParser.parse(response.json))
    }

    _ = try submit(
      SessionMessages.engineConfigure,
      EngineConfiguration.build(config: config, host: metadata, gesture: .uiKitDefault, hasInventorySource: true).json)
    _ = try submit(
      SessionMessages.sessionStart,
      SessionMessages.sessionStartInput(viewport: (412, 915), host: metadata, sessionEpoch: 0), atUs: 5_000_000)

    func inventory(_ names: [String]) -> String {
      let elements = names.map {
        "{\"fingerprint\":\"\($0)\",\"canonicalPath\":\"Page#0/Button#\($0)\","
          + "\"boundsNorm\":{\"left\":0.1,\"top\":0.2,\"width\":0.3,\"height\":0.1},\"tier\":\"interactive\",\"actions\":[\"tap\"]}"
      }
      return "{\"routeKey\":\"/home\",\"elements\":[" + elements.joined(separator: ",") + "]}"
    }

    let watcher = makeWatcher()
    let queue = TestQueues.engine()
    let past = HostTime(monoUs: -1_000_000_000_000, wallUs: 0)
    final class PastClock: HostClock {
      let time: HostTime
      init(_ time: HostTime) { self.time = time }
      func now() -> HostTime { time }
    }
    let timers = TimerExecutor(queue: queue, clock: PastClock(past)) { _, _ in }
    defer { queue.sync { timers.cancelAll() } }
    let dispatcher = EffectDispatcher(
      timers: timers, http: FakeHTTPSender(), frames: FrameHandleTable(), captures: RecordingCaptureSink(),
      scenes: watcher, post: { _, _ in }, log: { _ in })
    func run(_ effects: [Effect]) { queue.sync { effects.forEach(dispatcher.dispatch) } }

    // A captured frame: the host sends the source's inventory, which arms the watch.
    source.inventory = inventory(["aaaaaaaaaaaaaaaa"])
    watcher.onCapturedFrame(trigger: "initial")
    let initial = try XCTUnwrap(posts.last)
    XCTAssertEqual(initial.type, "scene.inventory")
    XCTAssertEqual(source.requests, [.capturedFrame(trigger: "initial")])
    let first = try submit(initial.type, initial.input, atUs: 6_000_000)
    XCTAssertTrue(first.effects.contains(.sceneWatch(armed: true)), "effects: \(first.effects)")
    XCTAssertTrue(first.response.text.contains("scene_inventory"), first.response.text)
    posts.removeAll()
    run(first.effects)
    XCTAssertTrue(watcher.isArmed)
    XCTAssertTrue(ticker.running)

    // A drawn frame goes to the engine, which opens a window.
    source.token += 1
    ticker.tick()
    let frame = try XCTUnwrap(posts.last)
    XCTAssertEqual(frame.type, "scene.frame")
    let window = try submit(frame.type, frame.input, atUs: 6_100_000)
    XCTAssertFalse(window.effects.isEmpty, "the frame opens a window")
    posts.removeAll()

    // The window ends quiet: the engine asks for a sample.
    source.inventory = inventory(["aaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbb"])
    let ended = try submit("timer.fired", "{\"timerId\":\"scene.window\"}", atUs: 6_500_000)
    XCTAssertTrue(ended.effects.contains(.sceneSample), "effects: \(ended.effects)")
    run(ended.effects)

    // The watcher's answer is accepted and, being new, recorded.
    let answer = try XCTUnwrap(posts.last)
    XCTAssertEqual(answer.type, "scene.inventory")
    let sampled = try submit(answer.type, answer.input, atUs: 6_510_000)
    XCTAssertTrue(sampled.response.text.contains("scene_inventory"), sampled.response.text)
  }

  /// A source that answers later (React Native asks JavaScript): it returns nil
  /// for each request and the adapter posts the result with
  /// `TugboatAdapters.sendSceneInventory`, which reaches the real engine through
  /// the evidence path. The first inventory arms the watch, a sample is
  /// requested and its asynchronous answer is recorded.
  func testAnAsyncSourceArmsTheRealEngineAndAnswersASampleLater() throws {
    final class LaterSource: SceneInventorySource {
      var requests: [SceneInventoryRequest] = []
      var token: UInt64 = 0
      func sampleInventory(for request: SceneInventoryRequest) -> String? {
        requests.append(request)
        return nil
      }
      var drawToken: UInt64 { token }
    }
    let later = LaterSource()
    let app = TugboatConfig.App(
      name: "Sample", version: "1.2", buildNumber: "7", appId: "com.example", installationId: "i-1")
    let device = DeviceSnapshot(
      id: "v-1", model: "iPhone", osVersion: "17.5", screenWidth: 390, screenHeight: 844, scale: 3,
      locale: LocaleSnapshot(language: "pt", country: "BR", script: "Latn"), timezone: "GMT-3")
    let config = TugboatConfig(
      collector: .init(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:3000")), apiKey: "k"), app: app)
    let metadata = HostMetadata(app: app, device: device)
    let bridge = try XCTUnwrap(EngineBridge.open())
    defer { bridge.close() }
    var sent: [(type: String, input: String)] = []
    let tap = TugboatAdapters.tapEvidenceForTesting { sent.append(($0, $1)) }
    defer { tap.close() }

    func submit(_ type: String, _ input: String, atUs: Int64? = nil) throws -> (response: EngineResponse, effects: [Effect]) {
      let at = atUs.map { HostTime(monoUs: $0, wallUs: 1_781_827_200_000_000 + $0) }
      let response = bridge.submit(Data(EngineMessage(type: type, inputJSON: input, at: at).json.utf8))
      XCTAssertEqual(response.status, TB_SESSION_OK, "\(type): \(response.text)")
      return (response, try EffectParser.parse(response.json))
    }
    _ = try submit(
      SessionMessages.engineConfigure,
      EngineConfiguration.build(config: config, host: metadata, gesture: .uiKitDefault, hasInventorySource: true).json)
    _ = try submit(
      SessionMessages.sessionStart,
      SessionMessages.sessionStartInput(viewport: (412, 915), host: metadata, sessionEpoch: 0), atUs: 5_000_000)

    func inventory(_ names: [String], extra: String = "") -> String {
      let elements = names.map {
        "{\"fingerprint\":\"\($0)\",\"canonicalPath\":\"Page#0/Button#\($0)\","
          + "\"boundsNorm\":{\"left\":0.1,\"top\":0.2,\"width\":0.3,\"height\":0.1},\"tier\":\"interactive\",\"actions\":[\"tap\"]}"
      }
      return "{\"routeKey\":\"/home\",\"elements\":[" + elements.joined(separator: ",") + "]" + extra + "}"
    }
    let watcher = SceneWatcher(source: later, ticker: ticker, clock: clock, main: { $0() }) { [unowned self] type, input in
      self.posts.append((type, input))
    }
    let queue = TestQueues.engine()
    final class PastClock: HostClock {
      func now() -> HostTime { HostTime(monoUs: -1_000_000_000_000, wallUs: 0) }
    }
    let timers = TimerExecutor(queue: queue, clock: PastClock()) { _, _ in }
    defer { queue.sync { timers.cancelAll() } }
    let dispatcher = EffectDispatcher(
      timers: timers, http: FakeHTTPSender(), frames: FrameHandleTable(), captures: RecordingCaptureSink(),
      scenes: watcher, post: { _, _ in }, log: { _ in })
    func run(_ effects: [Effect]) { queue.sync { effects.forEach(dispatcher.dispatch) } }

    // The host asks; the source has no answer yet, so nothing is posted by the host.
    watcher.onCapturedFrame(trigger: "initial")
    XCTAssertEqual(later.requests, [.capturedFrame(trigger: "initial")])
    XCTAssertTrue(posts.isEmpty)
    // The adapter answers later: the first inventory reaches the engine and arms the watch.
    TugboatAdapters.sendSceneInventory(inventory(["aaaaaaaaaaaaaaaa"], extra: ",\"trigger\":\"initial\""))
    let first = try XCTUnwrap(sent.last)
    XCTAssertEqual(first.type, "scene.inventory")
    let armed = try submit(first.type, first.input, atUs: 6_000_000)
    XCTAssertTrue(armed.effects.contains(.sceneWatch(armed: true)), "effects: \(armed.effects)")
    run(armed.effects)

    later.token += 1
    ticker.tick()
    let frame = try XCTUnwrap(posts.last)
    _ = try submit(frame.type, frame.input, atUs: 6_100_000)
    let ended = try submit("timer.fired", "{\"timerId\":\"scene.window\"}", atUs: 6_500_000)
    XCTAssertTrue(ended.effects.contains(.sceneSample), "effects: \(ended.effects)")
    run(ended.effects)
    XCTAssertEqual(later.requests.last, .resample)
    XCTAssertEqual(sent.count, 1, "the sample is answered later, not by the host")

    // The asynchronous answer is marked as a re-sample (its trigger dropped) and recorded.
    TugboatAdapters.sendSceneInventory(
      inventory(["aaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbb"], extra: ",\"trigger\":\"initial\""), resample: true)
    let answer = try XCTUnwrap(sent.last)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(answer.input.utf8)) as? [String: Any])
    XCTAssertEqual(object["resample"] as? Bool, true)
    XCTAssertNil(object["trigger"])
    let sampled = try submit(answer.type, answer.input, atUs: 6_520_000)
    XCTAssertTrue(sampled.response.text.contains("scene_inventory"), sampled.response.text)
  }

  func testACapturedFrameSendsTheSourcesInventoryLabelledAndNotAsAResample() throws {
    let watcher = makeWatcher()
    source.inventory = "{\"routeKey\":\"/home\",\"elements\":[],\"resample\":true}"
    watcher.onCapturedFrame(trigger: "tap")
    XCTAssertEqual(source.requests, [.capturedFrame(trigger: "tap")])
    let post = try XCTUnwrap(posts.first)
    XCTAssertEqual(post.type, "scene.inventory")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(post.input.utf8)) as? [String: Any])
    XCTAssertEqual(object["trigger"] as? String, "tap")
    XCTAssertNil(object["resample"])
    // The source's own label wins.
    source.inventory = "{\"routeKey\":\"/home\",\"elements\":[],\"trigger\":\"route\"}"
    watcher.onCapturedFrame(trigger: "tap")
    let second = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(posts[1].input.utf8)) as? [String: Any])
    XCTAssertEqual(second["trigger"] as? String, "route")
  }

  func testACapturedFrameWithNothingToSendOrAfterStopSendsNothing() {
    let watcher = makeWatcher()
    source.inventory = nil
    watcher.onCapturedFrame(trigger: "initial")
    XCTAssertTrue(posts.isEmpty)
    source.inventory = "{\"routeKey\":\"/home\",\"elements\":[]}"
    watcher.stop()
    watcher.onCapturedFrame(trigger: "initial")
    XCTAssertTrue(posts.isEmpty)
  }

  func testTheSceneTriggerOfACaptureRequestFollowsAndroid() throws {
    func trigger(_ json: String) throws -> String {
      let effect = try EffectParser.parse(Data("{\"effects\":[\(json)]}".utf8))
      guard case let .captureRequest(request) = try XCTUnwrap(effect.first) else { throw XCTSkip("not a capture") }
      return request.sceneTrigger
    }
    func capture(_ extra: String) -> String {
      "{\"type\":\"capture.request\",\"requestId\":\"capture-1\",\"force\":false,\"scale\":1\(extra)}"
    }
    XCTAssertEqual(try trigger(capture(",\"trigger\":\"initial\"")), "initial")
    XCTAssertEqual(try trigger(capture(",\"trigger\":\"lifecycle\"")), "resume")
    XCTAssertEqual(try trigger(capture(",\"trigger\":\"interaction\"")), "gesture")
    XCTAssertEqual(try trigger(capture(",\"trigger\":\"interaction\",\"inventoryTrigger\":\"tap\"")), "tap")
    XCTAssertEqual(try trigger(capture("")), "manual")
  }

  func testASampleAnswersWithTheInventoryMarkedResample() throws {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    source.inventory = "{\"routeKey\":\"/home\",\"elements\":[],\"trigger\":\"initial\"}"
    watcher.onSceneSample()
    XCTAssertEqual(source.samples, 1)
    XCTAssertEqual(posts.count, 1)
    let post = try XCTUnwrap(posts.first)
    XCTAssertEqual(post.type, "scene.inventory")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(post.input.utf8)) as? [String: Any])
    XCTAssertEqual(object["resample"] as? Bool, true)
    XCTAssertEqual(object["routeKey"] as? String, "/home")
    XCTAssertNil(object["trigger"], "the engine labels a re-sample itself")
  }

  func testASampleWithNothingToListSendsNothing() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    source.inventory = nil
    watcher.onSceneSample()
    XCTAssertEqual(source.samples, 1)
    XCTAssertTrue(posts.isEmpty)
  }

  func testASampleThatIsNotAJSONObjectIsDropped() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    source.inventory = "[1]"
    watcher.onSceneSample()
    XCTAssertTrue(posts.isEmpty)
  }

  func testASampleWhileDisarmedIsNotTaken() {
    let watcher = makeWatcher()
    watcher.onSceneSample()
    XCTAssertEqual(source.samples, 0)
    XCTAssertTrue(posts.isEmpty)
  }

  func testStopEndsTheWatchForGood() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    watcher.stop()
    XCTAssertFalse(ticker.running)
    watcher.onSceneWatch(armed: true)
    XCTAssertFalse(ticker.running, "a late arm after stop does not restart the ticker")
    watcher.onSceneSample()
    XCTAssertTrue(posts.isEmpty)
  }

  func testTheEnginesWatchEffectsReachTheSinkThroughTheDispatcher() throws {
    final class Recording: SceneWatchSink {
      var calls: [String] = []
      func onSceneWatch(armed: Bool) { calls.append("watch \(armed)") }
      func onSceneSample() { calls.append("sample") }
    }
    let sink = Recording()
    let json = """
      {"effects":[{"type":"scene.watch","armed":true},{"type":"scene.sample"},{"type":"scene.watch","armed":false}]}
      """
    let effects = try EffectParser.parse(Data(json.utf8))
    XCTAssertEqual(effects, [.sceneWatch(armed: true), .sceneSample, .sceneWatch(armed: false)])
    let queue = TestQueues.engine()
    let dispatcher = EffectDispatcher(
      timers: TimerExecutor(queue: queue) { _, _ in }, http: FakeHTTPSender(), frames: FrameHandleTable(),
      captures: RecordingCaptureSink(), scenes: sink, post: { _, _ in })
    queue.sync { effects.forEach(dispatcher.dispatch) }
    XCTAssertEqual(sink.calls, ["watch true", "sample", "watch false"])
  }

  func testAMalformedWatchEffectIsDroppedNotRunAsADisarm() throws {
    let effects = try EffectParser.parse(Data("{\"effects\":[{\"type\":\"scene.watch\"}]}".utf8))
    XCTAssertEqual(effects, [])
  }
}
