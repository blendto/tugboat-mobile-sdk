import XCTest

/// `Tugboat.start`'s frame-size options as the iOS module reads them (`CaptureSizingOptions.swift`, compiled
/// into this bundle on its own). Mirrors Android's `CaptureSizingOptionsTest`.
final class CaptureSizingOptionsTests: XCTestCase {
  func testNumbersPassThroughAndOtherTypesAreTheDefaults() {
    XCTAssertEqual(CaptureSizingOptions.pixelRatio(NSNumber(value: 1.5)), 1.5)
    XCTAssertEqual(CaptureSizingOptions.pixelRatio(NSNumber(value: 2)), 2)
    XCTAssertEqual(CaptureSizingOptions.degradedScale(NSNumber(value: 0.5)), 0.5)
    for bad: Any? in [nil, "1.5", NSNumber(value: true), kCFBooleanFalse as Any, ["a": 1]] {
      XCTAssertEqual(CaptureSizingOptions.pixelRatio(bad), 0.75, "\(String(describing: bad))")
      XCTAssertEqual(CaptureSizingOptions.degradedScale(bad), 0.8, "\(String(describing: bad))")
      XCTAssertNil(CaptureSizingOptions.limit(bad), "\(String(describing: bad))")
    }
  }

  func testLimitsAreWholePixelsOfAtLeastOne() {
    XCTAssertEqual(CaptureSizingOptions.limit(NSNumber(value: 720.0)), 720)
    XCTAssertEqual(CaptureSizingOptions.limit(NSNumber(value: 720.9)), 720)
    XCTAssertEqual(CaptureSizingOptions.limit(NSNumber(value: 1e12)), Int(Int32.max))
    for bad in [0, 0.5, -3, Double.nan, .infinity] {
      XCTAssertNil(CaptureSizingOptions.limit(NSNumber(value: bad)), "\(bad)")
    }
  }
}
