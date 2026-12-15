import Foundation
import XCTest

@testable import Tugboat

/// Calls of the handler the app installed before Tugboat's.
private let appHandlerCalls = Locked([String]())

private func appHandler(_ exception: NSException) {
  appHandlerCalls.withLock { $0.append(exception.name.rawValue) }
}

/// The `NSSetUncaughtExceptionHandler` chain, and fatal errors: written to
/// disk in the handler, put into the durable outbox under their own session
/// when it takes them in time, else sent into the next session.
final class FatalErrorTests: XCTestCase {
  private var original: UncaughtExceptionHook.Handler?
  private var sink: RecordingEvidenceSink!
  private var channel: EvidenceChannel!
  private var root: URL!
  private var store: FatalErrorStore!

  override func setUp() {
    super.setUp()
    original = NSGetUncaughtExceptionHandler()
    UncaughtExceptionHook.resetForTesting(restoring: nil)
    appHandlerCalls.withLock { $0 = [] }
    sink = RecordingEvidenceSink()
    channel = EvidenceChannel(clock: FakeClock(monoUs: 9_000, wallUs: 1_791_712_345_678_901), schedule: { $0() })
    root = FileManager.default.temporaryDirectory.appendingPathComponent("tugboat-fatal-\(UUID().uuidString)")
    store = FatalErrorStore(root: root)
  }

  override func tearDown() {
    UncaughtExceptionHook.resetForTesting(restoring: original)
    try? FileManager.default.removeItem(at: root)
    super.tearDown()
  }

  private func tracker(autocapture: Bool = true, messages: TugboatConfig.ErrorTracking.Messages = .keep)
    -> ErrorTracker
  {
    let tracker = ErrorTracker(channel: channel, store: store, buildId: { "BUILD-UUID" })
    tracker.configure(.init(autocapture: autocapture, messages: messages), installHook: false)
    return tracker
  }

  private func open(deliver: ((String, HostTime) -> Bool)? = nil) {
    channel.open(sink, fatal: FatalSession(sessionId: "session-crashed", deliver: deliver))
  }

  private let crash = NSException(name: .invalidArgumentException, reason: "unrecognized selector", userInfo: nil)

  // MARK: - The handler chain

  func testTheHookRecordsThenCallsTheHandlerInstalledBeforeIt() throws {
    open()
    NSSetUncaughtExceptionHandler(appHandler)
    UncaughtExceptionHook.install(tracker: tracker())
    let installed = try XCTUnwrap(NSGetUncaughtExceptionHandler())
    XCTAssertTrue(UncaughtExceptionHook.isOurs(installed))
    XCTAssertFalse(UncaughtExceptionHook.isOurs(try XCTUnwrap(UncaughtExceptionHook.previous)))

    installed(crash)
    XCTAssertEqual(appHandlerCalls.current, ["NSInvalidArgumentException"])
    XCTAssertEqual(store.pending().count, 1, "recorded before chaining on")
  }

  func testTheHookWorksWithNoEarlierHandler() throws {
    open()
    UncaughtExceptionHook.install(tracker: tracker())
    XCTAssertNil(UncaughtExceptionHook.previous)
    try XCTUnwrap(NSGetUncaughtExceptionHandler())(crash)
    XCTAssertEqual(store.pending().count, 1)
  }

  func testASecondInstallDoesNotChainTwice() throws {
    open()
    NSSetUncaughtExceptionHandler(appHandler)
    let tracker = self.tracker()
    UncaughtExceptionHook.install(tracker: tracker)
    UncaughtExceptionHook.install(tracker: tracker)
    tracker.configure(.init(autocapture: true))  // a later `start` installs again: still once
    XCTAssertFalse(UncaughtExceptionHook.isOurs(try XCTUnwrap(UncaughtExceptionHook.previous)))
    try XCTUnwrap(NSGetUncaughtExceptionHandler())(crash)
    XCTAssertEqual(appHandlerCalls.current.count, 1)
    XCTAssertEqual(store.pending().count, 1)
  }

  func testWithAutocaptureOffTheHookOnlyPassesTheExceptionOn() throws {
    open()
    NSSetUncaughtExceptionHandler(appHandler)
    UncaughtExceptionHook.install(tracker: tracker(autocapture: false))
    try XCTUnwrap(NSGetUncaughtExceptionHandler())(crash)
    XCTAssertEqual(appHandlerCalls.current.count, 1)
    XCTAssertTrue(store.pending().isEmpty)
  }

  // MARK: - Errors from their parts (React Native)

  func testAFatalErrorFromItsPartsIsWrittenToDiskWithItsBuildId() throws {
    open()
    let parts = [ErrorMessages.Exception(
      type: "Error", value: "boom", mechanism: "js_global", handled: false, stack: "    at render (main.jsbundle:1:2)")]
    tracker().capture(parts: parts, fatal: true, buildId: "com.example@1.0+7", properties: nil)

    XCTAssertTrue(sink.posts.isEmpty, "a fatal error takes the disk path, not the session's evidence")
    let pending = try XCTUnwrap(store.pending().first)
    let input = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(pending.inputJSON.utf8)) as? [String: Any])
    XCTAssertEqual(input["level"] as? String, "fatal")
    XCTAssertEqual(input["buildId"] as? String, "com.example@1.0+7")
    let first = try XCTUnwrap((input["exceptions"] as? [[String: Any]])?.first)
    XCTAssertEqual(first["mechanism"] as? NSDictionary, ["type": "js_global", "handled": false])
  }

  func testAFatalErrorFromItsPartsWithoutAutocaptureIsAFatalSessionEvent() throws {
    open()
    let parts = [ErrorMessages.Exception(type: "Error", value: nil, mechanism: "js_global", handled: false, stack: nil)]
    tracker(autocapture: false).capture(parts: parts, fatal: true, buildId: nil, properties: nil)

    XCTAssertTrue(store.pending().isEmpty)
    XCTAssertEqual(sink.posts.count, 1)
    XCTAssertEqual(sink.posts.first?.input["level"] as? String, "fatal")
    XCTAssertEqual(sink.posts.first?.input["buildId"] as? String, "BUILD-UUID")
  }

  func testTheUncaughtExceptionFilterPassesAnExceptionOnUnrecorded() throws {
    open()
    NSSetUncaughtExceptionHandler(appHandler)
    let tracker = tracker()
    UncaughtExceptionHook.install(tracker: tracker)
    tracker.uncaughtFilter.withLock { $0 = { $0.name.rawValue.hasPrefix("RCTFatalException") } }
    let installed = try XCTUnwrap(NSGetUncaughtExceptionHandler())

    installed(NSException(name: NSExceptionName("RCTFatalException: boom"), reason: "boom", userInfo: nil))
    XCTAssertEqual(appHandlerCalls.current, ["RCTFatalException: boom"])
    XCTAssertTrue(store.pending().isEmpty)

    installed(crash)
    XCTAssertEqual(store.pending().count, 1)
  }

  func testNothingIsWrittenWhileNoSessionRuns() {
    XCTAssertNil(tracker().recordFatal(crash))
    XCTAssertTrue(store.pending().isEmpty)
  }

  // MARK: - On disk, then the next launch

  func testAFatalErrorIsWrittenToDiskAndSentOnTheNextLaunch() throws {
    open()
    let id = try XCTUnwrap(tracker(messages: .drop).recordFatal(crash), "left on disk without a durable outbox")
    XCTAssertTrue(sink.posts.isEmpty, "nothing posted to the dying session without an outbox")
    let pending = try XCTUnwrap(store.pending().first)
    XCTAssertEqual(pending.id, id)
    XCTAssertEqual(pending.sessionId, "session-crashed")
    let input = jsonObject(pending.inputJSON)
    XCTAssertEqual(input["level"] as? String, "fatal")
    XCTAssertEqual(input["messages"] as? String, "drop")
    let thrown = try XCTUnwrap((input["exceptions"] as? [[String: Any]])?.first)
    XCTAssertEqual(thrown["type"] as? String, "NSInvalidArgumentException")
    XCTAssertNil(thrown["value"])
    XCTAssertEqual(thrown["mechanism"] as? NSDictionary, ["type": "nsexception", "handled": false])

    // The next launch: a new process (tracker, channel) over the same directory.
    let nextSink = RecordingEvidenceSink()
    let nextChannel = EvidenceChannel(clock: FakeClock(monoUs: 1_000, wallUs: 1), schedule: { $0() })
    let next = ErrorTracker(channel: nextChannel, store: FatalErrorStore(root: root), buildId: { "BUILD-UUID" })
    next.sendPendingFatalErrors()  // before a session: nothing sent, the file stays
    waitUntil { true }
    nextChannel.open(nextSink)
    next.sendPendingFatalErrors()
    waitUntil { nextSink.posts.count == 1 && self.store.pending().isEmpty }
    let post = try XCTUnwrap(nextSink.posts.first)
    XCTAssertEqual(post.type, "evidence.error")
    XCTAssertEqual(post.inputJSON, pending.inputJSON)
    let data = try XCTUnwrap(ConformanceEngine.record(type: post.type, inputJSON: post.inputJSON, atMonoUs: 1_000))
    XCTAssertEqual(data["level"] as? String, "fatal")
    next.sendPendingFatalErrors()
    waitUntil { true }
    XCTAssertEqual(nextSink.posts.count, 1, "sent once")
  }

  func testOnceTheOutboxHoldsTheErrorTheFileIsDeleted() throws {
    var delivered: [(String, HostTime)] = []
    open(deliver: { input, at in
      delivered.append((input, at))
      return true
    })
    XCTAssertNil(tracker().recordFatal(crash))
    XCTAssertTrue(store.pending().isEmpty)
    XCTAssertEqual(delivered.count, 1)
    XCTAssertEqual(delivered.first?.1.monoUs, 9_000)
    XCTAssertEqual(jsonObject(delivered[0].0)["level"] as? String, "fatal")
  }

  func testWhenTheOutboxDoesNotTakeItInTimeTheFileStays() throws {
    open(deliver: { _, _ in false })
    XCTAssertNotNil(tracker().recordFatal(crash))
    XCTAssertEqual(store.pending().count, 1)
  }

  // MARK: - The durable outbox path

  private func fatalEvents(session: String = "session-crashed") -> HTTPRequest {
    let event =
      "{\"id\":\"event-9\",\"sessionId\":\"\(session)\",\"eventType\":\"error\",\"payload\":{\"level\":\"fatal\",\"exceptions\":[]}}"
    return HTTPRequest(
      requestId: "http-9", lane: "events", path: "/v1/events/batch", timeoutMs: 15_000,
      body: .json("{\"events\":[\(event)]}"))
  }

  /// The engine stand-in: a flush makes the outbox record `request`, as the
  /// engine's `http.send` does, on another queue.
  private final class FlushingHost: EvidenceSink, FlushingSink {
    let outbox: Outbox
    let request: HTTPRequest?
    /// What the engine's executor sends to the collector.
    let collector: OutboxRecordingSender
    /// The engine's answers to the flush's request.
    let answers = Locked([TransportOutcome]())
    private(set) var posts: [String] = []

    init(outbox: Outbox, request: HTTPRequest?, collector: OutboxRecordingSender = OutboxRecordingSender()) {
      self.outbox = outbox
      self.request = request
      self.collector = collector
    }

    var isRunning: Bool { true }

    func postEvidence(type: String, inputJSON: String, at: HostTime) {
      posts.append(type)
    }

    func flush(at: HostTime) {
      guard let request = request else { return }
      let outbox = self.outbox
      DispatchQueue.global().async {
        let sender = OutboxSender(
          delegate: self.collector, outbox: outbox, context: OutboxRequests.context,
          frameBytes: OutboxRequests.jpeg)
        sender.send(request) { outcome in self.answers.withLock { $0.append(outcome) } }
      }
    }
  }

  func testTheOutboxWritesTheFatalErrorUnderItsOwnSession() throws {
    let harness = OutboxHarness()
    let outbox = harness.outbox()
    let host = FlushingHost(outbox: outbox, request: fatalEvents())
    let delivery = FatalDelivery(host: host, outbox: outbox, clock: FakeClock(monoUs: 1, wallUs: 1))
    XCTAssertTrue(delivery.deliver(inputJSON: "{}", at: HostTime(monoUs: 1, wallUs: 1)))
    XCTAssertEqual(host.posts, ["evidence.error"])
    XCTAssertEqual(outbox.snapshot().entries.map { $0.entry.sessionId }, ["session-crashed"])
    XCTAssertEqual(outbox.fatalGate.current, .written)
  }

  func testAFatalBatchTheCollectorAcceptedIsNotReplayedWhenTheDeleteNeverReachesDisk() throws {
    // The race seen on devices (iPhone 12, 4 of 4): the flush's live upload
    // reaches the collector, which accepts it, but the process dies before
    // the answer deletes the outbox entry, so the next launch replays it. The
    // dying process must not upload it: the outbox entry is the one copy,
    // sent by the next launch.
    let harness = OutboxHarness()
    let outbox = harness.outbox()
    let host = FlushingHost(outbox: outbox, request: fatalEvents())
    let delivery = FatalDelivery(host: host, outbox: outbox, clock: FakeClock(monoUs: 1, wallUs: 1))
    XCTAssertTrue(delivery.deliver(inputJSON: "{}", at: HostTime(monoUs: 1, wallUs: 1)))
    outbox.waitForWrites()
    // Whatever the crashing process uploaded, the collector accepted; the
    // answer never reaches the process (it died), so nothing deleted it.
    let uploads = host.collector.requests.filter { request in
      if case let .json(text) = request.body { return text.contains("\"event-9\"") }
      return false
    }.count

    // The next launch: a new outbox over the same directory replays what it holds.
    let replays = harness.outbox().snapshot().entries.filter { $0.entry.lane == "events" }.count

    XCTAssertEqual(uploads + replays, 1, "delivered exactly once")
    XCTAssertEqual(replays, 1, "the next launch's outbox replay is that delivery")
    waitUntil { host.answers.current == [.error] }
  }

  func testADyingProcessSendsBatchesWithoutAFatalErrorAsUsual() {
    let outbox = OutboxHarness().outbox()
    XCTAssertTrue(outbox.fatalGate.arm())
    let collector = OutboxRecordingSender()
    OutboxSender(
      delegate: collector, outbox: outbox, context: OutboxRequests.context, frameBytes: OutboxRequests.jpeg
    ).send(OutboxRequests.events(["tap-1"])) { _ in }
    XCTAssertEqual(collector.requests.count, 1)
  }

  func testAFatalErrorTheHandlerGaveUpOnIsNotWrittenToTheOutbox() throws {
    let harness = OutboxHarness()
    let outbox = harness.outbox()
    let host = FlushingHost(outbox: outbox, request: nil)
    var delivery = FatalDelivery(host: host, outbox: outbox, clock: FakeClock(monoUs: 1, wallUs: 1))
    delivery.timeout = 0.05
    let started = Date()
    XCTAssertFalse(delivery.deliver(inputJSON: "{}", at: HostTime(monoUs: 1, wallUs: 1)))
    XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    XCTAssertEqual(outbox.fatalGate.current, .abandoned)
    // The engine's request arrives after the handler gave up: the file is the only copy.
    OutboxSender(
      delegate: OutboxRecordingSender(), outbox: outbox, context: OutboxRequests.context,
      frameBytes: OutboxRequests.jpeg
    ).send(fatalEvents()) { _ in }
    OutboxSender(
      delegate: OutboxRecordingSender(), outbox: outbox, context: OutboxRequests.context,
      frameBytes: OutboxRequests.jpeg
    ).send(OutboxRequests.events(["tap-1"])) { _ in }
    XCTAssertEqual(outbox.snapshot().entries.map { $0.entry.key.contains("/e/") }, [true], "only the tap batch")
    XCTAssertEqual(harness.directories.count, 1)
  }

  func testAnIdleGateWritesAndSendsFatalErrorsAsUsual() {
    let harness = OutboxHarness()
    let outbox = harness.outbox()
    let collector = OutboxRecordingSender()
    OutboxSender(
      delegate: collector, outbox: outbox, context: OutboxRequests.context,
      frameBytes: OutboxRequests.jpeg
    ).send(fatalEvents(session: "later")) { _ in }
    XCTAssertEqual(outbox.snapshot().entries.map { $0.entry.sessionId }, ["later"])
    XCTAssertEqual(collector.requests.count, 1, "a later launch sends an earlier fatal error")
  }

  func testOnlyOneFatalErrorIsDeliveredPerProcess() {
    let gate = FatalOutboxGate()
    XCTAssertTrue(gate.arm())
    XCTAssertFalse(gate.arm())
  }

  private func waitUntil(timeout: TimeInterval = 2, _ condition: @escaping () -> Bool) {
    let done = expectation(description: "condition")
    func poll() {
      if condition() {
        done.fulfill()
      } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll)
      }
    }
    // Let the errors queue run what is already queued first.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll)
    wait(for: [done], timeout: timeout)
  }
}
