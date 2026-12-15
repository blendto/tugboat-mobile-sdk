import Foundation
import XCTest

@_spi(TugboatAdapters) @testable import Tugboat

private struct CheckoutError: LocalizedError {
  var errorDescription: String? { "card declined" }
}

private enum PlainError: Error {
  case outOfStock(sku: Int)
}

/// An `NSError` whose underlying error is set after it is made, for a cycle.
private final class CyclicError: NSError {
  var underlying: NSError?

  override var userInfo: [String: Any] {
    underlying.map { [NSUnderlyingErrorKey: $0] } ?? [:]
  }
}

/// `Tugboat.captureException`'s recording path (`ErrorTracker`): what it
/// sends to the engine, and what the real engine records from it.
final class ErrorTrackingTests: XCTestCase {
  private var clock: FakeClock!
  private var sink: RecordingEvidenceSink!
  private var channel: EvidenceChannel!
  private var root: URL!

  override func setUp() {
    super.setUp()
    clock = FakeClock(monoUs: 5_000, wallUs: 1_791_712_345_678_901)
    sink = RecordingEvidenceSink()
    channel = EvidenceChannel(clock: clock, schedule: { $0() })
    channel.open(sink, fatal: FatalSession(sessionId: "session-a", deliver: nil))
    root = FileManager.default.temporaryDirectory.appendingPathComponent("tugboat-errors-\(UUID().uuidString)")
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: root)
    super.tearDown()
  }

  private func tracker(_ messages: TugboatConfig.ErrorTracking.Messages = .keep) -> ErrorTracker {
    let tracker = ErrorTracker(channel: channel, store: FatalErrorStore(root: root), buildId: { "BUILD-UUID" })
    tracker.configure(.init(autocapture: false, messages: messages), installHook: false)
    return tracker
  }

  private func onlyPost(file: StaticString = #filePath, line: UInt = #line) throws -> RecordingEvidenceSink.Post {
    XCTAssertEqual(sink.posts.count, 1, file: file, line: line)
    let post = try XCTUnwrap(sink.posts.first, file: file, line: line)
    XCTAssertEqual(post.type, "evidence.error", file: file, line: line)
    return post
  }

  private func recorded(_ post: RecordingEvidenceSink.Post) throws -> [String: Any] {
    try XCTUnwrap(ConformanceEngine.record(type: post.type, inputJSON: post.inputJSON, atMonoUs: post.at.monoUs))
  }

  private func exceptions(_ object: [String: Any]) -> [[String: Any]] {
    object["exceptions"] as? [[String: Any]] ?? []
  }

  func testAnAdapterErrorFromItsPartsKeepsItsTypesStacksAndBuildId() throws {
    tracker(.drop).capture(
      parts: [
        .init(type: "TypeError", value: "card 4242", mechanism: "unhandled_rejection", handled: false,
          stack: "    at pay (main.jsbundle:1:10)"),
        .init(type: "Error", value: "cause", mechanism: "unhandled_rejection", handled: false, stack: nil),
      ], fatal: false, buildId: "bundle-7", properties: ["step": "pay"])
    let post = try onlyPost()
    XCTAssertFalse(post.inputJSON.contains("4242"))
    XCTAssertEqual(post.input["level"] as? String, "error")
    XCTAssertEqual(post.input["buildId"] as? String, "bundle-7")
    let entries = exceptions(post.input)
    XCTAssertEqual(entries.map { $0["type"] as? String }, ["TypeError", "Error"])
    XCTAssertEqual(entries[0]["mechanism"] as? NSDictionary, ["type": "unhandled_rejection", "handled": false])
    XCTAssertEqual(entries[0]["stacktrace"] as? NSDictionary, ["type": "raw", "raw": "    at pay (main.jsbundle:1:10)"])
    XCTAssertNil(entries[1]["stacktrace"])
  }

  func testWithoutErrorTrackingNothingIsRecorded() throws {
    XCTAssertNil(
      TugboatConfig(collector: .init(baseURL: URL(string: "https://collector.example.com")!, apiKey: "key"), app: .init(name: "App", version: "1", buildNumber: "1", appId: "a"))
        .errorTracking, "not set by default")
    let tracker = ErrorTracker(channel: channel, store: FatalErrorStore(root: root), buildId: { "BUILD-UUID" })
    tracker.configure(nil, installHook: false)
    tracker.capture(CheckoutError(), properties: nil, stack: [])
    tracker.capture(NSException(name: .genericException, reason: "x", userInfo: nil), properties: nil, stack: [])
    let parts = [ErrorMessages.Exception(type: "Error", value: "boom", mechanism: "js_global", handled: false, stack: nil)]
    tracker.capture(parts: parts, fatal: false, buildId: nil, properties: nil)
    tracker.capture(parts: parts, fatal: true, buildId: nil, properties: nil)
    XCTAssertTrue(sink.posts.isEmpty)
    XCTAssertTrue(FatalErrorStore(root: root).pending().isEmpty)

    // A later configuration that sets it records again; one that unsets it stops.
    tracker.configure(.init(), installHook: false)
    tracker.capture(CheckoutError(), properties: nil, stack: [])
    XCTAssertEqual(sink.posts.count, 1)
    tracker.configure(nil, installHook: false)
    tracker.capture(CheckoutError(), properties: nil, stack: [])
    XCTAssertEqual(sink.posts.count, 1)
  }

  func testCaptureExceptionRecordsAHandledManualError() throws {
    tracker().capture(
      CheckoutError(), properties: ["step": "payment", "attempt": 2], stack: ["0 App main", "1 libdyld start"])
    let post = try onlyPost()
    XCTAssertEqual(post.at.monoUs, 5_000)
    let input = post.input
    XCTAssertEqual(input["level"] as? String, "error")
    XCTAssertEqual(input["messages"] as? String, "keep")
    XCTAssertEqual(input["buildId"] as? String, "BUILD-UUID")
    let thrown = try XCTUnwrap(exceptions(input).first)
    XCTAssertEqual(thrown["type"] as? String, String(reflecting: CheckoutError.self))
    XCTAssertTrue((thrown["type"] as? String ?? "").hasSuffix("CheckoutError"))
    XCTAssertEqual(thrown["value"] as? String, "card declined")
    XCTAssertEqual(thrown["mechanism"] as? NSDictionary, ["type": "manual", "handled": true])
    XCTAssertEqual(thrown["stacktrace"] as? NSDictionary, ["type": "raw", "raw": "0 App main\n1 libdyld start"])

    let data = try recorded(post)
    XCTAssertEqual(data["level"] as? String, "error")
    XCTAssertEqual(data["buildId"] as? String, "BUILD-UUID")
    XCTAssertEqual(data["properties"] as? NSDictionary, ["attempt": 2, "step": "payment"])
    XCTAssertEqual(
      data["capture"] as? NSDictionary,
      ["messages": "keep", "truncated": false, "droppedExceptions": 0, "droppedProperties": 0])
    XCTAssertEqual(exceptions(data).count, 1)
  }

  func testASwiftErrorWithoutADescriptionSendsItsDescription() throws {
    tracker().capture(PlainError.outOfStock(sku: 7), properties: nil, stack: [])
    let thrown = try XCTUnwrap(exceptions(try onlyPost().input).first)
    XCTAssertTrue((thrown["type"] as? String ?? "").hasSuffix("PlainError"))
    XCTAssertEqual(thrown["value"] as? String, "outOfStock(sku: 7)")
    XCTAssertNil(thrown["stacktrace"], "an empty stack is not sent")
  }

  func testNSErrorCausesAreSentInOrderWithTheStackOnTheThrownOneOnly() throws {
    let db = NSError(domain: "db", code: 1, userInfo: [NSLocalizedDescriptionKey: "disk full"])
    let repository = NSError(domain: "repo", code: 2, userInfo: [NSUnderlyingErrorKey: db])
    let checkout = NSError(domain: "checkout", code: 3, userInfo: [NSUnderlyingErrorKey: repository])
    tracker().capture(checkout, properties: nil, stack: ["0 frame"])
    let sent = exceptions(try onlyPost().input)
    XCTAssertEqual(sent.map { $0["type"] as? String }, ["checkout (3)", "repo (2)", "db (1)"])
    XCTAssertEqual(sent[2]["value"] as? String, "disk full")
    XCTAssertNotNil(sent[0]["stacktrace"])
    XCTAssertNil(sent[1]["stacktrace"])
    XCTAssertEqual(Set(sent.map { $0["mechanism"] as? NSDictionary }), [["type": "manual", "handled": true]])
    XCTAssertEqual(exceptions(try recorded(try onlyPost())).count, 3)
  }

  func testACauseCycleStopsAtTheFirstRepeat() throws {
    let first = CyclicError(domain: "a", code: 1)
    let second = CyclicError(domain: "b", code: 2)
    first.underlying = second
    second.underlying = first
    tracker().capture(first, properties: nil, stack: [])
    XCTAssertEqual(exceptions(try onlyPost().input).map { $0["type"] as? String }, ["a (1)", "b (2)"])
  }

  func testTheCauseWalkStopsAtTheEleventhEntrySoTheEngineCountsTheCut() throws {
    var error = NSError(domain: "e", code: 14)
    for code in (0..<14).reversed() {
      error = NSError(domain: "e", code: code, userInfo: [NSUnderlyingErrorKey: error])
    }
    tracker().capture(error, properties: nil, stack: [])
    let post = try onlyPost()
    XCTAssertEqual(exceptions(post.input).count, 11)
    let data = try recorded(post)
    XCTAssertEqual(exceptions(data).count, 10)
    XCTAssertEqual((data["capture"] as? [String: Any])?["droppedExceptions"] as? Int, 1)
    XCTAssertEqual((data["capture"] as? [String: Any])?["truncated"] as? Bool, true)
  }

  func testMessagesDropSendsNoValue() throws {
    let cause = NSError(domain: "db", code: 1, userInfo: [NSLocalizedDescriptionKey: "user 42's card"])
    let error = NSError(
      domain: "checkout", code: 3, userInfo: [NSLocalizedDescriptionKey: "secret", NSUnderlyingErrorKey: cause])
    tracker(.drop).capture(error, properties: nil, stack: [])
    let post = try onlyPost()
    XCTAssertFalse(post.inputJSON.contains("secret"))
    XCTAssertFalse(post.inputJSON.contains("user 42"))
    XCTAssertEqual(post.input["messages"] as? String, "drop")
    XCTAssertTrue(exceptions(post.input).allSatisfy { $0["value"] == nil })
    let data = try recorded(post)
    XCTAssertEqual((data["capture"] as? [String: Any])?["messages"] as? String, "drop")
    XCTAssertEqual((data["capture"] as? [String: Any])?["truncated"] as? Bool, false)
  }

  func testLongValuesAndStacksAreCutBeforeSending() throws {
    let value = String(repeating: "é", count: 3_000)
    let lines = (0..<300).map { "\($0) frame" }
    let error = NSError(domain: "d", code: 1, userInfo: [NSLocalizedDescriptionKey: value])
    tracker().capture(error, properties: nil, stack: lines)
    let thrown = try XCTUnwrap(exceptions(try onlyPost().input).first)
    XCTAssertEqual((thrown["value"] as? String)?.utf16.count, 1_025)
    let raw = try XCTUnwrap((thrown["stacktrace"] as? [String: Any])?["raw"] as? String)
    XCTAssertEqual(raw.filter { $0 == "\n" }.count, 129)
    let data = try recorded(try onlyPost())
    let kept = try XCTUnwrap(exceptions(data).first)
    XCTAssertEqual((kept["value"] as? String)?.utf16.count, 1_024)
    XCTAssertEqual(((kept["stacktrace"] as? [String: Any])?["raw"] as? String)?.filter { $0 == "\n" }.count, 128)
    XCTAssertEqual((data["capture"] as? [String: Any])?["truncated"] as? Bool, true)
  }

  func testARawStackIsCutToWholeCharactersOfItsFirstBytes() {
    let raw = String(repeating: "ü", count: 10_000)  // 2 bytes each
    let cut = ErrorMessages.elideRaw(raw)
    XCTAssertEqual(cut.utf8.count, 16_388)
    XCTAssertEqual(ErrorMessages.elideRaw("a" + raw).utf8.count, 16_387, "half a character is not sent")
    XCTAssertEqual(ErrorMessages.elideRaw("short\n"), "short\n")
  }

  func testNothingIsRecordedWithoutASession() {
    channel.close()
    tracker().capture(CheckoutError(), properties: nil, stack: [])
    tracker().capture(NSException(name: .genericException, reason: "x"), properties: nil, stack: [])
    XCTAssertTrue(sink.posts.isEmpty)
  }

  func testPropertiesTheEncodingCannotCarryAreDroppedNotThrown() throws {
    tracker().capture(
      CheckoutError(), properties: ["ok": "yes", "nan": Double.nan, "object": NSObject(), "nested": ["a": [1, 2]]],
      stack: [])
    let data = try recorded(try onlyPost())
    let properties = try XCTUnwrap(data["properties"] as? [String: Any])
    XCTAssertEqual(properties["ok"] as? String, "yes")
    XCTAssertNil(properties["object"])
  }

  func testAHandledNSExceptionSendsItsNameReasonAndUnderlyingError() throws {
    let cause = NSError(domain: "io", code: 5)
    let exception = NSException(
      name: .invalidArgumentException, reason: "bad index", userInfo: [NSUnderlyingErrorKey: cause])
    tracker().capture(exception, properties: nil, stack: ["0 caller"])
    let sent = exceptions(try onlyPost().input)
    XCTAssertEqual(sent.map { $0["type"] as? String }, ["NSInvalidArgumentException", "io (5)"])
    XCTAssertEqual(sent[0]["value"] as? String, "bad index")
    XCTAssertEqual(sent[0]["mechanism"] as? NSDictionary, ["type": "manual", "handled": true])
    XCTAssertEqual((sent[0]["stacktrace"] as? [String: Any])?["raw"] as? String, "0 caller", "never raised: the caller's stack")
  }

  func testCaptureFromManyThreadsAtOnce() {
    let tracker = self.tracker()
    DispatchQueue.concurrentPerform(iterations: 50) { index in
      tracker.capture(NSError(domain: "t", code: index), properties: ["i": index], stack: Thread.callStackSymbols)
    }
    XCTAssertEqual(sink.posts.count, 50)
  }

  func testErrorTrackingBuildIdOverridesTheExecutablesUUID() throws {
    let tracker = ErrorTracker(channel: channel, store: FatalErrorStore(root: root), buildId: { "BUILD-UUID" })
    tracker.configure(.init(buildId: "symbols-42"), installHook: false)
    tracker.capture(CheckoutError(), properties: nil, stack: [])
    XCTAssertEqual(try onlyPost().input["buildId"] as? String, "symbols-42")

    // An adapter's own build id still wins (React Native's JavaScript errors).
    let parts = [ErrorMessages.Exception(type: "Error", value: nil, mechanism: "js_global", handled: false, stack: nil)]
    tracker.capture(parts: parts, fatal: false, buildId: "bundle-7", properties: nil)
    XCTAssertEqual(sink.posts.last?.input["buildId"] as? String, "bundle-7")

    // Blank keeps the default.
    tracker.configure(.init(buildId: "  "), installHook: false)
    tracker.capture(CheckoutError(), properties: nil, stack: [])
    XCTAssertEqual(sink.posts.last?.input["buildId"] as? String, "BUILD-UUID")
  }

  func testAFatalErrorCarriesTheConfiguredBuildId() throws {
    let store = FatalErrorStore(root: root)
    let tracker = ErrorTracker(channel: channel, store: store, buildId: { "BUILD-UUID" })
    tracker.configure(.init(autocapture: true, buildId: "symbols-42"), installHook: false)
    XCTAssertNotNil(tracker.recordFatal(NSException(name: .rangeException, reason: "x", userInfo: nil)))
    let input = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(try XCTUnwrap(store.pending().first).inputJSON.utf8)) as? [String: Any])
    XCTAssertEqual(input["buildId"] as? String, "symbols-42")
  }

  func testTheBuildIdIsTheMainExecutablesUUID() throws {
    let id = try XCTUnwrap(BuildId.main)
    XCTAssertNotNil(UUID(uuidString: id))
    XCTAssertEqual(id, id.uppercased())
  }

  #if canImport(UIKit)
  func testTheFacadeRecordsThroughTheRunningSession() throws {
    var posts: [(String, String)] = []
    let tap = TugboatAdapters.tapEvidenceForTesting { posts.append(($0, $1)) }
    defer {
      tap.close()
      ErrorTracker.shared.configure(nil, installHook: false)
    }
    Tugboat.captureException(CheckoutError())
    XCTAssertTrue(posts.isEmpty, "nothing without errorTracking")
    ErrorTracker.shared.configure(.init(), installHook: false)
    Tugboat.captureException(CheckoutError(), properties: ["k": "v"])
    Tugboat.captureException(NSException(name: .rangeException, reason: "out of range"))
    XCTAssertEqual(posts.map { $0.0 }, ["evidence.error", "evidence.error"])
    let first = jsonObject(posts[0].1)
    let stack = ((first["exceptions"] as? [[String: Any]])?.first?["stacktrace"] as? [String: Any])?["raw"] as? String
    XCTAssertTrue(stack?.contains("TugboatTests") ?? false, "the caller's stack: \(stack ?? "none")")
  }
  #endif
}
