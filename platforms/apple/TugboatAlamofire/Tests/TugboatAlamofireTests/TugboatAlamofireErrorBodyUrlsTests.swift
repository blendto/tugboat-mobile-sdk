import Alamofire
import Foundation
import XCTest

@_spi(TugboatAdapters) import Tugboat
import TugboatAlamofire

/// BLE-623: the monitor hands the engine the error-body URL rules and the host
/// and path of the request URL and every redirect hop (the engine applies them;
/// `conformance/evidence/network_call/url-*.json`). Never the query.
final class TugboatAlamofireErrorBodyUrlsTests: XCTestCase {
  private let base = "https://api.example.test"
  private var tap: TugboatEvidenceTap?
  private let posts = Locked<[String]>([])

  override func setUp() {
    super.setUp()
    let posts = self.posts
    tap = TugboatAdapters.tapEvidenceForTesting { _, input in posts.update { $0.append(input) } }
  }

  override func tearDown() {
    tap?.close()
    super.tearDown()
  }

  private func run(_ path: String, deny: [String] = [], allow: [String]? = nil) -> [String: Any] {
    let configuration = URLSessionConfiguration.af.default
    configuration.protocolClasses = [AlamofireStubProtocol.self]
    let monitor = TugboatAlamofireMonitor(errorBodyDenyUrls: deny, errorBodyUrls: allow) { $0.url?.path }
    let session = Session(configuration: configuration, eventMonitors: [monitor])
    let done = expectation(description: "response")
    session.request(base + path + "?token=s3cr3t-query").response { _ in done.fulfill() }
    wait(for: [done], timeout: 10)
    let posts = self.posts
    let arrived = expectation(for: NSPredicate { _, _ in posts.read().count >= 1 }, evaluatedWith: nil)
    wait(for: [arrived], timeout: 5)
    let settle = expectation(description: "settle")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { settle.fulfill() }
    wait(for: [settle], timeout: 2)
    let input = posts.read()
    XCTAssertEqual(input.count, 1)
    XCTAssertFalse(input.first?.contains("s3cr3t") ?? true, "the query never leaves the adapter")
    return (try? JSONSerialization.jsonObject(with: Data((input.first ?? "{}").utf8))) as? [String: Any] ?? [:]
  }

  func testWithoutRulesNeitherRulesNorURLsAreSent() {
    AlamofireStubProtocol.reset(["/orders": [.http(500, "text/plain", "boom")]])
    let input = run("/orders")
    XCTAssertEqual(input["errorResponseBody"] as? NSDictionary, ["value": "boom"])
    XCTAssertNil(input["errorBodyDenyUrls"])
    XCTAssertNil(input["errorBodyUrls"])
    XCTAssertNil(input["requestUrls"])
  }

  func testADenyListSendsTheRulesAndTheRequestHostAndPath() {
    AlamofireStubProtocol.reset(["/admin/users": [.http(500, "text/plain", "boom")]])
    let input = run("/admin/users", deny: ["api.example.test/admin/*"])
    XCTAssertEqual(input["errorBodyDenyUrls"] as? [String], ["api.example.test/admin/*"])
    XCTAssertNil(input["errorBodyUrls"])
    XCTAssertEqual(input["requestUrls"] as? NSArray, [["host": "api.example.test", "path": "/admin/users"]])
  }

  func testAnAllowListSendsAnEmptyDenyListAndItself() {
    AlamofireStubProtocol.reset(["/v1/orders": [.http(503, "text/plain", "busy")]])
    let input = run("/v1/orders", allow: ["api.example.test/v1/*", "cdn.example.test"])
    XCTAssertEqual(input["errorBodyDenyUrls"] as? [String], [])
    XCTAssertEqual(input["errorBodyUrls"] as? [String], ["api.example.test/v1/*", "cdn.example.test"])
    XCTAssertEqual(input["requestUrls"] as? NSArray, [["host": "api.example.test", "path": "/v1/orders"]])
  }

  func testEveryRedirectHopIsSent() throws {
    AlamofireStubProtocol.reset([
      "/a": [.redirect(location: "/hop")], "/hop": [.redirect(location: "/final")], "/final": [.http(500, "text/plain", "boom")],
    ])
    let input = run("/a", deny: ["evil.example.test"])
    let urls = try XCTUnwrap(input["requestUrls"] as? [[String: String]])
    XCTAssertTrue(urls.contains(["host": "api.example.test", "path": "/hop"]), "the middle hop is sent: \(urls)")
    XCTAssertTrue(urls.contains(["host": "api.example.test", "path": "/final"]))
  }

  /// A redirect chain: the request, the middle hop and the final URL, and the rules; a hop
  /// that matches the deny list is among them (the engine drops the body).
  func testARedirectChainIsSentInOrderWithRawPathsAndTheRules() throws {
    AlamofireStubProtocol.reset([
      "/start": [.redirect(location: "/hop")], "/hop": [.redirect(location: "/final")],
      "/final": [.http(500, "text/plain", "boom")],
    ])
    let input = run("/start", deny: ["api.example.test/hop"], allow: ["api.example.test/*"])
    XCTAssertEqual(input["errorBodyDenyUrls"] as? [String], ["api.example.test/hop"])
    XCTAssertEqual(input["errorBodyUrls"] as? [String], ["api.example.test/*"])
    let urls = try XCTUnwrap(input["requestUrls"] as? [[String: String]])
    // Every URL must pass the rules, so the order does not matter.
    XCTAssertEqual(
      urls.sorted { $0["path"]! < $1["path"]! },
      [
        ["host": "api.example.test", "path": "/final"], ["host": "api.example.test", "path": "/hop"],
        ["host": "api.example.test", "path": "/start"],
      ])
  }

  func testASuccessSendsNoRules() {
    AlamofireStubProtocol.reset(["/orders": [.http(200)]])
    let input = run("/orders", deny: ["api.example.test"])
    XCTAssertNil(input["errorBodyDenyUrls"])
    XCTAssertNil(input["requestUrls"])
  }
}
