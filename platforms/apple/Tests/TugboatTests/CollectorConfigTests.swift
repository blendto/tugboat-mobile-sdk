import Foundation
import XCTest

@testable import Tugboat

final class CollectorConfigTests: XCTestCase {
  func testAnAPIKeyAloneDeliversToTugboatsCollector() {
    XCTAssertEqual(
      TugboatConfig.Collector.defaultBaseURL.absoluteString, "https://collector.gettugboat.com")
    let collector = TugboatConfig.Collector(apiKey: "key")
    XCTAssertEqual(collector.baseURL, TugboatConfig.Collector.defaultBaseURL)
    XCTAssertEqual(collector.apiKey, "key")
  }

  func testAGivenBaseURLIsKept() {
    let url = URL(string: "http://127.0.0.1:3000")!
    XCTAssertEqual(TugboatConfig.Collector(baseURL: url, apiKey: "key").baseURL, url)
  }
}
