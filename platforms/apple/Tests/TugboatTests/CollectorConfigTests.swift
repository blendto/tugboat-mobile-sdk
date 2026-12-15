import Foundation
import XCTest

@testable import Tugboat

final class CollectorConfigTests: XCTestCase {
  func testAGivenBaseURLIsKept() {
    let url = URL(string: "http://127.0.0.1:3000")!
    let collector = TugboatConfig.Collector(baseURL: url, apiKey: "key")
    XCTAssertEqual(collector.baseURL, url)
    XCTAssertEqual(collector.apiKey, "key")
  }
}
