import XCTest

/// BLE-671: `networkRoutes` and `networkUnmatchedRoutes` (`ReactNativeRoutes.swift`, compiled into this
/// bundle on its own), run against `conformance/network/route_patterns.json`: the file the Android
/// `RoutePatternsTest` and `npm test` also run. Mirrors `RoutePatternsTest.kt`.
final class ReactNativeRoutesTests: XCTestCase {
  /// The repository's `conformance/`, found from this file: sdks/react-native/example/ios/RnExampleTests/.
  private var conformance: URL {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<6 { url.deleteLastPathComponent() }
    return url.appendingPathComponent("conformance")
  }

  private func read(_ relative: String) throws -> [String: Any] {
    let data = try Data(contentsOf: conformance.appendingPathComponent(relative))
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  func testEveryCaseRecordsTheRoutePinned() throws {
    let cases = try XCTUnwrap(read("network/route_patterns.json")["cases"] as? [[String: Any]])
    XCTAssertGreaterThanOrEqual(cases.count, 80)
    for item in cases {
      let name = try XCTUnwrap(item["name"] as? String)
      let routes = ReactNativeRoutes.from(
        networkRoutes: item["networkRoutes"], networkUnmatchedRoutes: item["networkUnmatchedRoutes"])
      let expected = item["route"] is NSNull ? nil : item["route"] as? String
      let path = try XCTUnwrap(item["path"] as? String)
      XCTAssertEqual(routes.route(path), expected, name)
      XCTAssertEqual(routes.warning != nil, (item["warns"] as? Bool) ?? false, "\(name) warns")
    }
  }

  func testNormalisationMatchesTheEnginesUrlPathVectors() throws {
    // The port of normalize_url_path reads every raw path the way the engine does.
    let vectors = try XCTUnwrap(read("url_path_vectors.json")["vectors"] as? [[String: Any]])
    XCTAssertGreaterThanOrEqual(vectors.count, 15)
    for vector in vectors {
      let name = try XCTUnwrap(vector["name"] as? String)
      let path = try XCTUnwrap(vector["path"] as? String)
      let raw = (vector["swiftPath"] ?? vector["rawPath"] ?? vector["path"]) as? String
      XCTAssertEqual(ReactNativeRoutes.normalizePath(try XCTUnwrap(raw)), path, name)
    }
  }

  func testAPatternLongerThanTheRouteLimitIsRefused() {
    XCTAssertNotNil(ReactNativeRoutes.compile("/" + String(repeating: "a", count: 255)))
    XCTAssertNil(ReactNativeRoutes.compile("/" + String(repeating: "a", count: 256)))
    XCTAssertNotNil(
      ReactNativeRoutes.from(networkRoutes: ["/" + String(repeating: "a", count: 256)], networkUnmatchedRoutes: nil).warning)
  }

  func testNothingConfiguredIsTheShippedBehaviour() {
    let none = ReactNativeRoutes.from(networkRoutes: nil, networkUnmatchedRoutes: nil)
    XCTAssertNil(none.warning)
    XCTAssertEqual(none.route("/reset/token"), "/reset/token")
    XCTAssertEqual(ReactNativeRoutes.from(networkRoutes: [String](), networkUnmatchedRoutes: "path").route("/a"), "/a")
    XCTAssertEqual(ReactNativeRoutes.from(networkRoutes: NSNull(), networkUnmatchedRoutes: NSNull()).route("/a"), "/a")
  }

  func testTheWarningNamesTheRefusedPattern() throws {
    let warning = try XCTUnwrap(
      ReactNativeRoutes.from(networkRoutes: ["/orders/:id?x=1"], networkUnmatchedRoutes: nil).warning)
    XCTAssertTrue(warning.contains("/orders/:id?x=1"), warning)
    XCTAssertTrue(warning.contains("not recorded"), warning)
  }

  func testTheQueryIsNeverPartOfThePathTheMatcherSees() throws {
    // `route(of:)` hands the matcher `percentEncodedPath`, which has no query.
    let url = try XCTUnwrap(URL(string: "https://api.example.com/orders/8841?email=a@b.com&token=t"))
    let path = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath)
    let routes = ReactNativeRoutes.from(networkRoutes: ["/orders/:id"], networkUnmatchedRoutes: "drop")
    XCTAssertEqual(routes.route(path), "/orders/:id")
  }
}
