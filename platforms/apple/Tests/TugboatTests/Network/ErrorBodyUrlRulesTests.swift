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

  func testDotSegmentsAreResolvedAndRunsOfSlashesCollapsed() {
    XCTAssertEqual(RequestHostPath.normalized(""), "/")
    XCTAssertEqual(RequestHostPath.normalized("/"), "/")
    XCTAssertEqual(RequestHostPath.normalized("/a//b/./c"), "/a/b/c")
    XCTAssertEqual(RequestHostPath.normalized("/a/b/../c"), "/a/c")
    XCTAssertEqual(RequestHostPath.normalized("/a/b/"), "/a/b/")
    XCTAssertEqual(RequestHostPath.normalized("/a/b/.."), "/a/")
    XCTAssertEqual(RequestHostPath.normalized("/../a"), "/a")
    XCTAssertEqual(RequestHostPath.normalized("/a%2Fb"), "/a%2Fb", "escapes stay as the encoded path has them")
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
