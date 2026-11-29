import XCTest

/// Drives the sample app along the same path as the Android device run, so a
/// capture collector sees a comparable session. A script, not a test suite: it
/// only fails when an element it needs never appears.
///
/// - `testFullFlow`: cold launch, Catalog (tabs, a chip, grid toggle), Home,
///   Browse (scroll), Cart, Shipping (type), Payment (type a card number),
///   Profile, Scroll playground (every section), Network (all 10 buttons).
/// - `testSevenTaps`: a second launch with the first seven taps of the flow,
///   for fingerprint stability.
/// - `testTextInputLab`: the BLE-686 text input lab (taps, focus, masks), logging `STEP` lines for
///   `tools/inputcheck.py`.
/// - `testMaskLab`: the BLE-644 mask lab, step by step with long waits, logging
///   `STEP <n> <name> <start> <end>` (unix seconds) for `tools/maskcheck_ios.py`.
final class RnExampleUITests: XCTestCase {
  private let app = XCUIApplication()

  override func setUp() {
    continueAfterFailure = false
    // A phone asks once for local-network access (the collector on the LAN).
    addUIInterruptionMonitor(withDescription: "system alert") { alert in
      for label in ["Allow", "OK"] where alert.buttons[label].exists {
        alert.buttons[label].tap()
        return true
      }
      return false
    }
  }

  func testFullFlow() {
    app.launch()
    sevenTaps()

    // Browse: scroll the feed.
    tap("home-browse")
    scroll("browse-list", up: 4)
    back()

    // Cart: add a product first, or "Continue to shipping" stays disabled.
    tap("tab-catalog")
    tap("product-add-canvas-weekender")
    tap("tab-home")
    tap("home-cart")
    tap("cart-continue-shipping")
    type("shipping-name", "Ada Lovelace")
    type("shipping-email", "ada@example.com")
    dismissKeyboard()
    tap("shipping-continue")
    type("payment-card-number", "4111111111111111")
    back()  // Shipping
    back()  // Cart
    back()  // Home
    // The pops can take longer on a phone: go back until the tab bar is there.
    for _ in 0..<3 where !element("tab-profile").waitForExistence(timeout: 5) { back() }

    tap("tab-profile")
    tap("profile-push")
    tap("profile-density-compact")
    tap("tab-home")

    // Scroll playground: each section.
    tap("home-scroll")
    scroll("scroll-vertical", up: 3)
    swipe("scroll-carousel", left: 3)
    swipe("scroll-nested", left: 2)
    back()

    // Network: all ten calls, then give the last responses time to land.
    tap("home-network")
    for id in [
      "fetch-get", "fetch-post", "fetch-404", "fetch-500", "fetch-fail",
      "xhr-get", "xhr-post", "xhr-404", "xhr-500", "xhr-fail",
    ] {
      tap("network-\(id)")
      Thread.sleep(forTimeInterval: 0.6)
    }
    Thread.sleep(forTimeInterval: 8)
    back()
    Thread.sleep(forTimeInterval: 3)
  }

  /// BLE-671: the three route-pattern calls of the Network screen (`networkRoutes` in `src/tugboat.ts`):
  /// two recorded as `/orders/:id` and `/users/:userId/addresses`, one unmatched (its path).
  func testRoutePatterns() {
    app.launch()
    tap("home-network")
    for id in ["route-orders", "route-addresses", "route-unmatched"] {
      tap("network-\(id)")
      Thread.sleep(forTimeInterval: 0.6)
    }
    Thread.sleep(forTimeInterval: 8)
    back()
    Thread.sleep(forTimeInterval: 3)
  }

  func testSevenTaps() {
    app.launch()
    sevenTaps()
    Thread.sleep(forTimeInterval: 3)
  }

  /// BLE-683: the fixed tap script of `tools/script-main.txt` (BLE-726) on iOS, steps found by visible
  /// text so one script serves builds with and without `testID`s. The script path comes from the
  /// `TEST_RUNNER_TUGBOAT_TAP_SCRIPT` environment variable. Each step prints `STEP<TAB>time<TAB>step`,
  /// which `tools/run-matrix-ios.sh` turns into `steps.tsv` for `tools/metrics.py`.
  /// Coordinates in the script are Android pixels on a 720 x 1560 screen, scaled to this screen.
  func testTapScript() throws {
    let path = try XCTUnwrap(ProcessInfo.processInfo.environment["TUGBOAT_TAP_SCRIPT"], "TEST_RUNNER_TUGBOAT_TAP_SCRIPT is not set")
    let script = try String(contentsOfFile: path, encoding: .utf8)
    app.launch()
    Thread.sleep(forTimeInterval: 7)
    let window = app.windows.firstMatch
    let size = window.frame.size
    func point(_ x: Double, _ y: Double) -> XCUICoordinate {
      window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x / 720 * size.width, dy: y / 1560 * size.height))
    }
    var lastItem: String?  // BLE-749: the list item the script tapped last; `tap Like` taps in its row
    for raw in script.split(separator: "\n") {
      let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
        .trimmingCharacters(in: .whitespaces) ?? ""
      if line.isEmpty { continue }
      let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
      let rest = parts.count > 1 ? parts[1] : ""
      print("STEP\t\(Date().timeIntervalSince1970)\t\(line)")
      switch parts[0] {
      case "tap":
        if rest == "Like" {
          tapLike(inRowOf: lastItem)
        } else {
          if rest.hasPrefix("Item ") { lastItem = rest }
          textElement(rest).tap()
        }
      case "tapat":
        let pieces = rest.split(separator: " ").map(String.init)
        let text = pieces.dropLast(2).joined(separator: " ")
        if text.hasPrefix("Item ") { lastItem = text }
        let dx = (Double(pieces[pieces.count - 2]) ?? 0) / 720 * size.width
        let dy = (Double(pieces[pieces.count - 1]) ?? 0) / 1560 * size.height
        textElement(text).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: dx, dy: dy)).tap()
      case "tapxy":
        let v = rest.split(separator: " ").compactMap { Double($0) }
        point(v[0], v[1]).tap()
      case "swipe":
        let v = rest.split(separator: " ").compactMap { Double($0) }
        point(v[0], v[1]).press(forDuration: 0.1, thenDragTo: point(v[2], v[3]))
      case "wait":
        Thread.sleep(forTimeInterval: Double(rest) ?? 1)
      default:
        break
      }
      Thread.sleep(forTimeInterval: 1.2)
    }
    Thread.sleep(forTimeInterval: 3)
    XCUIDevice.shared.press(.home)  // backgrounds the app so the session flushes
    Thread.sleep(forTimeInterval: 5)
  }

  /// BLE-749: taps the Like button inside the first list row that is on screen (as the Android driver does).
  /// The row is one accessible element whose label ends with ", Like" (the row is a TouchableOpacity, so iOS
  /// folds the Like text into it), so the button has no element of its own: tap the row at the button's place,
  /// near its right edge (x = 0.94 of the row, as on Android), not at the row's centre, which is the row's own
  /// tap. `firstMatch` would be row 0 even when it is scrolled away, and XCUITest then scrolls it back into view
  /// and taps during that scroll's momentum, which lands as a scroll: pick a hittable row below the chip bar and
  /// wait until it has stopped moving.
  private func tapLike(inRowOf item: String?) {
    // The row of the item the script tapped just before (its title starts the row's label), so the choice
    // does not depend on where the list happens to stop scrolling (item 8 or 9 first below the bar); without
    // such an item, any row.
    let rows = app.descendants(matching: .any).matching(
      item.map { NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", $0 + ", ", ", Like") }
        ?? NSPredicate(format: "label ENDSWITH %@", ", Like"))
    // A row that is hittable can still sit partly under the chip bar above the list, where a tap at its
    // button lands on a chip: take only rows that start below the bar.
    let bar = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Popular")).firstMatch
    var row: XCUIElement?
    var last = CGRect.null
    var still = 0
    let deadline = Date().addingTimeInterval(15)
    while still < 3 && Date() < deadline {
      let top = bar.exists ? bar.frame.maxY : 0
      let hittable = rows.allElementsBoundByIndex.first { $0.exists && $0.isHittable && $0.frame.minY >= top }
      if let hittable = hittable {
        let now = hittable.frame
        still = (row != nil && now == last) ? still + 1 : 0
        row = hittable
        last = now
      } else {
        still = 0
        row = nil
      }
      Thread.sleep(forTimeInterval: 0.25)
    }
    guard let target = row else {
      XCTFail("no Like row on screen")
      return
    }
    target.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
  }

  /// The element whose accessibility label is `text` (or starts with `text, `, as a tab with an icon does).
  private func textElement(_ text: String) -> XCUIElement {
    // Android's "Navigate up" is the native header's back button, unlabelled alike on iOS.
    if text == "Navigate up" {
      let back = app.navigationBars.buttons.element(boundBy: 0)
      XCTAssertTrue(back.waitForExistence(timeout: 15), "no back button")
      return back
    }
    let query = app.descendants(matching: .any).matching(
      NSPredicate(format: "label == %@ OR label BEGINSWITH %@ OR label ENDSWITH %@", text, text + ", ", ", " + text))
    if query.firstMatch.waitForExistence(timeout: 8) { return query.firstMatch }
    // A tab written "🏠, Home" on Android: iOS may name it only "Home" (the bottom-most match is the tab bar).
    let word = text.components(separatedBy: ", ").last ?? text
    let loose = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", word))
    XCTAssertTrue(loose.firstMatch.waitForExistence(timeout: 15), "text not found on screen: \(text)")
    return loose.allElementsBoundByIndex.last ?? loose.firstMatch
  }

  /// BLE-644 on a simulator or device: opens the Mask lab and walks the same steps as the Android driver
  /// (`tools/maskdrive.py`), waiting for the capture to settle after each. Each step's start and end time
  /// go to the test log and to `/tmp/rn-mask-steps.txt`; `tools/maskcheck_ios.py` maps them to the frames
  /// the collector received.
  func testMaskLab() {
    let log = "/tmp/rn-mask-steps.txt"
    try? FileManager.default.removeItem(atPath: log)
    var n = 0
    func step(_ name: String, wait: TimeInterval = 5, _ action: () -> Void) {
      n += 1
      let start = Date().timeIntervalSince1970
      action()
      Thread.sleep(forTimeInterval: wait)
      let line = String(format: "STEP %d %@ %.3f %.3f", n, name.replacingOccurrences(of: " ", with: "_"), start, Date().timeIntervalSince1970)
      print(line)
      if let handle = FileHandle(forWritingAtPath: log) ?? {
        FileManager.default.createFile(atPath: log, contents: nil)
        return FileHandle(forWritingAtPath: log)
      }() {
        handle.seekToEndOfFile()
        handle.write((line + "\n").data(using: .utf8)!)
        handle.closeFile()
      }
    }

    app.launch()
    Thread.sleep(forTimeInterval: 6)
    step("lab-screen") { tap("home-mask-lab") }
    step("unwrap-marks-control") { tap("lab-unwrap") }
    step("wrap-marks-again") { tap("lab-unwrap") }
    step("native-stack-push") { tap("lab-push") }
    back()
    step("cover-screen-transparent-modal") { tap("lab-cover") }
    step("cover-closed") { tap("lab-cover-close") }
    step("tabs-tab-a-active") { tap("lab-tabs") }
    // The tab bar button: found by its label, not by position.
    step("tabs-tab-b-active") {
      let tab = app.tabBars.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lab B'")).firstMatch
      let fallback = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Lab B'")).firstMatch
      let target = tab.waitForExistence(timeout: 10) ? tab : fallback
      XCTAssertTrue(target.waitForExistence(timeout: 20), "the Lab B tab never appeared")
      target.tap()
      tap("lab-tab-b-action")
    }

    app.terminate()
    app.launch()
    Thread.sleep(forTimeInterval: 6)
    step("relaunch-lab-screen") { tap("home-mask-lab") }
    step("fail-closed-expect-missing-mark") { tap("lab-expect") }
    step("mark-released") { tap("lab-release") }
    // A React Native Modal is presented by UIKit outside the root view. Its magenta view has no mark.
    step("rn-modal-open") { tap("lab-modal") }
    step("rn-modal-closed") { tap("lab-modal-close") }
    step("rn-modal-fail-closed-expect-missing-mark") {
      tap("lab-expect")
      tap("lab-modal")
    }
    step("rn-modal-fail-closed-closed-and-released") {
      tap("lab-modal-close")
      tap("lab-release")
    }
  }

  /// The BLE-686 text input lab: a tap on a plain and on a secure `TextInput`, typing, and leaving each.
  /// Logs `STEP <n> <name> <start> <end>` to /tmp/rn-input-steps.txt for `tools/inputcheck.py --ios`.
  func testTextInputLab() {
    let log = "/tmp/rn-input-steps.txt"
    try? FileManager.default.removeItem(atPath: log)
    FileManager.default.createFile(atPath: log, contents: nil)
    var n = 0
    func step(_ name: String, wait: TimeInterval = 5, _ action: () -> Void) {
      n += 1
      let start = Date().timeIntervalSince1970
      action()
      Thread.sleep(forTimeInterval: wait)
      let line = String(format: "STEP %d %@ %.3f %.3f\n", n, name, start, Date().timeIntervalSince1970)
      print(line)
      if let handle = FileHandle(forWritingAtPath: log) {
        handle.seekToEndOfFile()
        handle.write(line.data(using: .utf8)!)
        handle.closeFile()
      }
    }

    app.launch()
    Thread.sleep(forTimeInterval: 6)
    step("lab-screen") { tap("home-input-lab") }
    step("plain-focused-typed") {
      tap("input-lab-plain")
      element("input-lab-plain").typeText("hello")
    }
    step("plain-left") { dismissKeyboard() }
    step("secure-focused-typed") {
      tap("input-lab-secure")
      element("input-lab-secure").typeText("hunter2")
    }
    step("secure-left") { dismissKeyboard() }
  }

  /// Memory and time while scrolling the Browse feed, on a running app.
  func testScrollPerformance() {
    app.launch()
    tap("home-browse")
    let options = XCTMeasureOptions()
    options.iterationCount = 3
    measure(metrics: [XCTMemoryMetric(application: app), XCTClockMetric()], options: options) {
      scroll("browse-list", up: 4)
      scroll("browse-list", down: 4)
    }
  }

  // MARK: Steps

  private func sevenTaps() {
    // A system alert (local network access on a phone) can swallow the first tap.
    Thread.sleep(forTimeInterval: 4)
    for _ in 0..<3 {
      tap("tab-catalog")
      if element("catalog-tab-new").waitForExistence(timeout: 6) { break }
    }
    tap("catalog-tab-new")
    tap("catalog-chip-bags")
    tap("catalog-toggle-view")
    tap("catalog-tab-popular")
    tap("catalog-tab-featured")
    tap("tab-home")
  }

  // MARK: Helpers

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: id).firstMatch
  }

  private func tap(_ id: String, timeout: TimeInterval = 30) {
    let target = element(id)
    XCTAssertTrue(target.waitForExistence(timeout: timeout), "\(id) never appeared")
    target.tap()
    Thread.sleep(forTimeInterval: 0.4)
  }

  private func type(_ id: String, _ text: String) {
    let field = app.textFields[id].exists ? app.textFields[id] : element(id)
    XCTAssertTrue(field.waitForExistence(timeout: 30), "\(id) never appeared")
    field.tap()
    field.typeText(text)
    Thread.sleep(forTimeInterval: 0.4)
  }

  private func dismissKeyboard() {
    let key = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'return'")).firstMatch
    if key.exists { key.tap() }
    Thread.sleep(forTimeInterval: 0.4)
  }

  private func scroll(_ id: String, up count: Int) {
    let target = element(id)
    XCTAssertTrue(target.waitForExistence(timeout: 30), "\(id) never appeared")
    for _ in 0..<count { target.swipeUp() }
  }

  private func scroll(_ id: String, down count: Int) {
    let target = element(id)
    XCTAssertTrue(target.waitForExistence(timeout: 30), "\(id) never appeared")
    for _ in 0..<count { target.swipeDown() }
  }

  private func swipe(_ id: String, left count: Int) {
    let target = element(id)
    XCTAssertTrue(target.waitForExistence(timeout: 30), "\(id) never appeared")
    for _ in 0..<count { target.swipeLeft() }
  }

  private func back() {
    let button = app.navigationBars.buttons.element(boundBy: 0)
    XCTAssertTrue(button.waitForExistence(timeout: 30), "no back button")
    button.tap()
    Thread.sleep(forTimeInterval: 0.6)
  }
}
