#if canImport(ObjectiveC)
import Foundation
import XCTest

@testable import Tugboat

/// BLE-623: the per-URL error-body rules in the URLSession adapter. The
/// engine applies them (`conformance/evidence/network_call/url-*.json`, run in
/// `EvidenceConformanceTests`); this checks what the adapter hands it: the
/// rules, and the host and path of the request URL and every redirect hop,
/// never the query.
final class ErrorBodyUrlRulesTests: XCTestCase {
  private let base = "https://api.example.test"
  private var fixture: EvidenceFixture!

  override func setUp() {
    super.setUp()
    fixture = EvidenceFixture()
  }

  // MARK: - Host and path

  func testHostIsLowercasedAndTheQueryNeverRead() throws {
    let url = try XCTUnwrap(URL(string: "https://API.Example.Test:8443/v1/orders?token=s3cr3t#frag"))
    let hostPath = try XCTUnwrap(RequestHostPath(url))
    XCTAssertEqual(hostPath, RequestHostPath(try XCTUnwrap(URL(string: "https://api.example.test/v1/orders")))!)
    XCTAssertEqual(hostPath.host, "api.example.test")
    XCTAssertEqual(hostPath.path, "/v1/orders")
  }

  /// `conformance/url_path_vectors.json`: the host (ASCII, punycode for an internationalized name)
  /// and the raw percent-encoded path this host sends the engine for each raw URL. The engine
  /// normalises the path to Dart's form (its own test checks every `swiftPath` normalises to `path`),
  /// so a deny rule that works in Flutter works here too.
  func testRawURLsReadAsPinnedInTheSharedVectors() throws {
    let file = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("conformance/url_path_vectors.json")
    let doc = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    let vectors = try XCTUnwrap(doc["vectors"] as? [[String: String]])
    XCTAssertGreaterThanOrEqual(vectors.count, 15)
    for vector in vectors {
      let name = vector["name"] ?? "?"
      let url = try XCTUnwrap(URL(string: try XCTUnwrap(vector["url"])), name)
      let read = try XCTUnwrap(RequestHostPath(url), name)
      XCTAssertEqual(read.host, vector["host"], "\(name) host")
      XCTAssertEqual(read.path, vector["swiftPath"] ?? vector["rawPath"] ?? vector["path"], "\(name) path")
    }
  }

  func testAnInternationalizedHostIsReadInPunycode() throws {
    let unicode = try XCTUnwrap(RequestHostPath(try XCTUnwrap(URL(string: "https://b\u{00FC}cher.example/admin"))))
    XCTAssertEqual(unicode.host, "xn--bcher-kva.example")
    let ascii = try XCTUnwrap(RequestHostPath(try XCTUnwrap(URL(string: "https://xn--bcher-kva.example/admin"))))
    XCTAssertEqual(ascii, unicode)
    XCTAssertEqual(try XCTUnwrap(RequestHostPath(try XCTUnwrap(URL(string: "http://[::1]:8080/x")))).host, "::1")
  }

  func testMalformedOptionsFailClosed() {
    // Unset: nothing restricted.
    XCTAssertEqual(ErrorBodyUrlRules.options(denyUrls: nil, urls: nil).denyUrls, [])
    XCTAssertNil(ErrorBodyUrlRules.options(denyUrls: NSNull(), urls: NSNull()).urls)
    let good = ErrorBodyUrlRules.options(denyUrls: ["a.test/x"] as NSArray, urls: ["b.test"] as NSArray)
    XCTAssertEqual(good.denyUrls, ["a.test/x"])
    XCTAssertEqual(good.urls, ["b.test"])
    XCTAssertFalse(good.malformed)
    // A string, a number, a non-string entry: allow no URL, so no body is kept.
    for bad: Any in ["api.example.com/auth/*", 7, ["ok.test", 3] as NSArray, [NSNull()] as NSArray] {
      for options in [
        ErrorBodyUrlRules.options(denyUrls: bad, urls: nil), ErrorBodyUrlRules.options(denyUrls: ["ok.test"], urls: bad),
      ] {
        XCTAssertTrue(options.malformed)
        XCTAssertEqual(options.urls, [], "an empty allow list keeps no body")
        XCTAssertNotNil(ErrorBodyUrlRules(denyUrls: options.denyUrls, urls: options.urls))
      }
    }
  }

  func testRulesAreReadForEveryTaskFromAProvider() throws {
    NetworkStubProtocol.reset(["/orders": .ok(500, "text/plain", "boom")])
    final class Deny: @unchecked Sendable { var list: [String] = [] }
    let deny = Deny()
    let provider: @Sendable () -> ErrorBodyUrlRules? = { ErrorBodyUrlRules(denyUrls: deny.list, urls: nil) }
    let delegate = RecordingSessionDelegate(completed: expectation(description: "first"))
    let recorder = NetworkTaskRecorder(
      routeResolver: { $0.url?.path }, rulesProvider: provider, channel: fixture.channel)
    let session = URLSession(
      configuration: NetworkStubProtocol.configuration(),
      delegate: InstrumentedSessionDelegate(wrapping: delegate, recorder: recorder), delegateQueue: nil)
    session.dataTask(with: URLRequest(url: URL(string: base + "/orders")!)).resume()
    wait(for: [delegate.completed], timeout: 10)
    fixture.drain()
    XCTAssertNil(fixture.sink.posts.first?.input["errorBodyDenyUrls"], "no rules yet: nothing sent")
    // The deny list tightens on the live session: the next task obeys it.
    deny.list = ["api.example.test"]
    let second = RecordingSessionDelegate(completed: expectation(description: "second"))
    let session2 = URLSession(
      configuration: NetworkStubProtocol.configuration(),
      delegate: InstrumentedSessionDelegate(wrapping: second, recorder: recorder), delegateQueue: nil)
    session2.dataTask(with: URLRequest(url: URL(string: base + "/orders")!)).resume()
    wait(for: [second.completed], timeout: 10)
    let deadline = Date().addingTimeInterval(30)
    while fixture.sink.posts.count < 2 && Date() < deadline {
      fixture.drain()
      Thread.sleep(forTimeInterval: 0.01)
    }
    XCTAssertEqual(fixture.sink.posts.count, 2)
    XCTAssertEqual(fixture.sink.posts.last?.input["errorBodyDenyUrls"] as? [String], ["api.example.test"])
  }

  func testAURLWithoutAHostCannotBeJudged() {
    XCTAssertNil(RequestHostPath(URL(string: "/relative/path")!))
    XCTAssertNil(RequestHostPath.all([URL(string: "https://a.test/x"), URL(string: "/relative")]))
    XCTAssertNil(RequestHostPath.all([]))
    XCTAssertNil(RequestHostPath.all([nil]))
    XCTAssertEqual(
      RequestHostPath.all([URL(string: "https://a.test/x"), nil, URL(string: "https://A.test/x?q=1")])?.count, 1,
      "an absent URL is skipped and a repeat is sent once")
  }

  func testNoRulesMeansNoRulesObject() {
    XCTAssertNil(ErrorBodyUrlRules(denyUrls: [], urls: nil))
    XCTAssertNotNil(ErrorBodyUrlRules(denyUrls: ["a"], urls: nil))
    XCTAssertNotNil(ErrorBodyUrlRules(denyUrls: [], urls: []), "an empty allow list restricts everything")
  }

  // MARK: - Through a real URLSession and the real engine

  private func session(
    delegate: URLSessionDelegate, deny: [String] = [], allow: [String]? = nil
  ) -> URLSession {
    let recorder = NetworkTaskRecorder(
      routeResolver: { $0.url?.path }, errorBodyDenyUrls: deny, errorBodyUrls: allow, channel: fixture.channel)
    return URLSession(
      configuration: NetworkStubProtocol.configuration(),
      delegate: InstrumentedSessionDelegate(wrapping: delegate, recorder: recorder), delegateQueue: nil)
  }

  private func run(_ path: String, deny: [String] = [], allow: [String]? = nil) throws -> (
    input: [String: Any], recorded: [String: Any]?
  ) {
    let delegate = RecordingSessionDelegate(completed: expectation(description: "completed"))
    let session = self.session(delegate: delegate, deny: deny, allow: allow)
    session.dataTask(with: URLRequest(url: URL(string: base + path + "?token=s3cr3t-query")!)).resume()
    wait(for: [delegate.completed], timeout: 10)
    let deadline = Date().addingTimeInterval(30)
    while fixture.sink.posts.isEmpty && Date() < deadline {
      fixture.drain()
      Thread.sleep(forTimeInterval: 0.01)
    }
    Thread.sleep(forTimeInterval: 0.2)
    fixture.drain()
    let post = try XCTUnwrap(fixture.sink.posts.first)
    XCTAssertFalse(post.inputJSON.contains("s3cr3t"), "the query never leaves the adapter: \(post.inputJSON)")
    let recorded = try ConformanceEngine.record(type: post.type, inputJSON: post.inputJSON, atMonoUs: 1_000_000)
    return (post.input, recorded)
  }

  func testWithoutRulesTheBodyIsKeptAndNoURLIsSent() throws {
    NetworkStubProtocol.reset(["/orders": .ok(500, "text/plain", "boom")])
    let result = try run("/orders")
    XCTAssertNil(result.input["requestUrls"])
    XCTAssertNil(result.input["errorBodyDenyUrls"])
    XCTAssertEqual(result.recorded?["errorResponseBody"] as? String, "boom")
  }

  func testRawPathsAreSentAndTheEngineNormalisesThem() throws {
    NetworkStubProtocol.reset(["/%61dmin/users": .ok(500, "text/plain", "boom")])
    let result = try run("/%61dmin/users", deny: ["api.example.test/admin/*"])
    XCTAssertEqual(
      result.input["requestUrls"] as? NSArray, [["host": "api.example.test", "path": "/%61dmin/users"]],
      "the host sends the raw path")
    XCTAssertNil(result.recorded?["errorResponseBody"], "the engine reads /%61dmin/users as /admin/users")
  }

  func testADenyMatchDropsTheBody() throws {
    NetworkStubProtocol.reset(["/admin/users": .ok(500, "text/plain", "boom")])
    let result = try run("/admin/users", deny: ["api.example.test/admin/*"])
    XCTAssertEqual(result.input["errorBodyDenyUrls"] as? [String], ["api.example.test/admin/*"])
    XCTAssertEqual(result.input["requestUrls"] as? NSArray, [["host": "api.example.test", "path": "/admin/users"]])
    XCTAssertNil(result.recorded?["errorResponseBody"])
    XCTAssertEqual(result.recorded?["statusCode"] as? Int, 500, "the call is still recorded")
  }

  func testADenyForAnotherHostKeepsTheBody() throws {
    NetworkStubProtocol.reset(["/orders": .ok(500, "text/plain", "boom")])
    let result = try run("/orders", deny: ["other.example.test"])
    XCTAssertEqual(result.recorded?["errorResponseBody"] as? String, "boom")
  }

  func testAnAllowListKeepsOnlyMatchingURLs() throws {
    NetworkStubProtocol.reset(["/v1/orders": .ok(503, "text/plain", "busy"), "/v2/orders": .ok(503, "text/plain", "busy")])
    XCTAssertEqual(
      try run("/v1/orders", allow: ["api.example.test/v1/*"]).recorded?["errorResponseBody"] as? String, "busy")
    fixture = EvidenceFixture()
    XCTAssertNil(try run("/v2/orders", allow: ["api.example.test/v1/*"]).recorded?["errorResponseBody"])
  }

  func testARedirectHopMatchingADenyPatternDropsTheBody() throws {
    NetworkStubProtocol.reset([
      "/a": .redirect(location: "/hop"), "/hop": .redirect(location: "/final"),
      "/final": .ok(500, "text/plain", "boom"),
    ])
    let result = try run("/a", deny: ["api.example.test/hop"])
    let urls = try XCTUnwrap(result.input["requestUrls"] as? [[String: String]])
    XCTAssertTrue(urls.contains(["host": "api.example.test", "path": "/hop"]), "the middle hop is sent: \(urls)")
    XCTAssertNil(result.recorded?["errorResponseBody"], "a hop that is not the final URL still counts")
  }
}
#endif
