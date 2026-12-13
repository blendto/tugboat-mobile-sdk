import XCTest

/// The cross-navigator claim walk (`tool/dev/nested-nav-walk`, BLE-926) on
/// the nested navigator screens (`-TugboatNestedNav YES`). One tap per step,
/// in the order of `tool/dev/nested-nav-walk/swiftui.json`, two seconds
/// apart, then the app goes to the background so the session is uploaded.
///
/// The collector comes from the test runner's environment
/// (`TEST_RUNNER_TUGBOAT_COLLECTOR_URL=<url> xcodebuild test …`), else the
/// sample's default. Skipped unless `TUGBOAT_NESTED_NAV_WALK` is set, so a
/// plain `xcodebuild test` of the sample does not run it.
final class NestedNavWalkUITests: XCTestCase {
  private let pause: TimeInterval = 2

  func testNestedNavigatorWalk() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipIf(env["TUGBOAT_NESTED_NAV_WALK"] == nil, "set TEST_RUNNER_TUGBOAT_NESTED_NAV_WALK=1 to run the walk")
    continueAfterFailure = false

    let app = XCUIApplication()
    app.launchArguments += ["-TugboatNestedNav", "YES"]
    if let url = env["TUGBOAT_COLLECTOR_URL"] {
      app.launchArguments += ["-TugboatCollectorURL", url]
    }
    // iOS asks once for local-network access when the collector is on the LAN.
    addUIInterruptionMonitor(withDescription: "Local network") { alert in
      for title in ["Allow", "OK"] where alert.buttons[title].exists {
        alert.buttons[title].tap()
        return true
      }
      return false
    }
    app.launch()
    XCTAssertTrue(app.buttons["home_open_item"].waitForExistence(timeout: 30), "home_list is shown")
    allowLocalNetworkIfAsked()
    Thread.sleep(forTimeInterval: 3)

    // 1-2. Same navigator (home stack): push and pop.
    tap(app.buttons["home_open_item"])
    tap(app.buttons["home_detail_back"])
    // 3. Child to parent: a tap in the home stack presents the paywall on the root.
    tap(app.buttons["home_open_paywall"])
    // 4. Same navigator (root): close the paywall.
    tap(app.buttons["paywall_close"])
    // 5. A tab tap right after returning from the root-level screen.
    tap(app.tabBars.buttons["Profile tab"])
    // 6. A tab switch from inside a tab.
    tap(app.buttons["profile_go_home"])
    // 7. Sibling: a tap in the home stack pushes on the profile stack.
    tap(app.buttons["home_show_in_profile"])
    // 8. Same navigator (profile stack): pop.
    tap(app.buttons["profile_detail_back"])

    // Background, so the session's events and frames are uploaded.
    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 10)
  }

  private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) exists", file: file, line: line)
    element.tap()
    Thread.sleep(forTimeInterval: pause)
  }

  /// Taps "Allow" on the local-network alert if SpringBoard shows it.
  private func allowLocalNetworkIfAsked() {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = springboard.alerts.buttons["Allow"]
    if allow.waitForExistence(timeout: 3) {
      allow.tap()
    }
  }
}
