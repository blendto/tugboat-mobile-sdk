import Foundation
import XCTest

@testable import Tugboat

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
    var token: UInt64?
    private(set) var samples = 0

    func sampleInventory() -> String? {
      samples += 1
      return inventory
    }

    var drawToken: UInt64? { token }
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
    ticker.tick()
    XCTAssertEqual(posts.map { $0.type }, ["scene.frame"])
    XCTAssertEqual(posts.first?.input, "{}")
  }

  func testFramesAreThrottledToOnePerHundredMilliseconds() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    // 60 Hz for 250 ms: ticks at 0, 16, 32, ... ms.
    for index in 0..<16 {
      clock.monoUs = 1_000_000 + Int64(index) * 16_667
      ticker.tick()
    }
    XCTAssertEqual(watcher.tickCount, 16)
    // Reports at 0 ms, then at the first tick 100 ms or more later (100.002 ms), then at 200.004 ms.
    XCTAssertEqual(posts.count, 3)
    clock.monoUs += 100_000
    ticker.tick()
    XCTAssertEqual(posts.count, 4)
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
    ticker.tick()
    watcher.onSceneWatch(armed: false)
    XCTAssertEqual(ticker.stops, 1)
    XCTAssertFalse(ticker.running)
    clock.monoUs += 1_000_000
    ticker.tick()
    ticker.onTick?()  // a tick already in flight is ignored too
    XCTAssertEqual(posts.count, 1)
    XCTAssertFalse(watcher.isArmed)
  }

  func testRearmingAfterADisarmReportsAtOnce() {
    let watcher = makeWatcher()
    watcher.onSceneWatch(armed: true)
    ticker.tick()
    watcher.onSceneWatch(armed: false)
    watcher.onSceneWatch(armed: true)
    ticker.tick()
    XCTAssertEqual(ticker.starts, 2)
    XCTAssertEqual(posts.count, 2)
  }

  func testATickWithoutANewDrawIsNotAFrameWhenTheSourceCanTell() {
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
