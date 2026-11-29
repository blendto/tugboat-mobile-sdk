#if canImport(UIKit)
import UIKit
import XCTest

@_spi(TugboatAdapters) @testable import Tugboat

/// BLE-738: a tap is rooted at the nearest screen marker above the hit view (`Tugboat.screenLayout`: a
/// `nativeID` `tugboat-route:<route key>`), so a tab bar keeps the route that encloses it on every tab.
/// The marker is no segment and no kept view, but an ordinal scope: what is inside it does not count
/// toward the ordinals of siblings outside it.
final class ReactNativeRouteMarkerTests: XCTestCase {
  private var hosted: HostedWindow?
  private let screens = ScreenTracker.shared
  private let paths = "{\"tabs-route\":\"Tabs\",\"home-key\":\"Tabs/Home\",\"feed-key\":\"Tabs/Feed\"}"

  override func setUp() {
    super.setUp()
    screens.reset()
    screens.seedsFirstScreen = true
    TugboatAdapters.setReactNativeIdentity(testIdInPath: true)
  }

  override func tearDown() {
    TugboatAdapters.clearHostNavigation()
    TugboatAdapters.setReactNativeIdentity(testIdInPath: nil)
    hosted?.close()
    hosted = nil
    screens.reset()
    super.tearDown()
  }

  private struct Tree {
    let window: UIWindow
    let content: UIView
    let tabBarButton: UIView
    let homeButton: UIView
  }

  private func rn(in parent: UIView, _ frame: CGRect, id: String? = nil, marker: String? = nil, accessible: Bool = false) -> FakeRNView {
    let view = FakeRNView(frame: frame)
    view.isAccessibilityElement = accessible
    view.accessibilityIdentifier = id
    view.nativeId = marker.map { ReactNativeViews.routeMarkerPrefix + $0 }
    parent.addSubview(view)
    return view
  }

  // Tabs screen (marker) > [Home screen (marker) > Buy button, tab bar button]
  private func makeTree(markers: Bool) -> Tree {
    var content: UIView!
    var tabBarButton: UIView!
    var homeButton: UIView!
    let controller = UIViewController()
    controller.view.backgroundColor = .white
    let tabs = rn(in: controller.view, CGRect(x: 0, y: 0, width: 390, height: 844), marker: markers ? "tabs-route" : nil)
    let home = rn(in: tabs, CGRect(x: 0, y: 0, width: 390, height: 700), marker: markers ? "home-key" : nil)
    homeButton = rn(in: home, CGRect(x: 20, y: 100, width: 200, height: 50), id: "buy", accessible: true)
    tabBarButton = rn(in: tabs, CGRect(x: 20, y: 760, width: 100, height: 50), id: "tab-feed", accessible: true)
    content = tabs
    let window = HostedWindow(controller: controller)
    hosted = window
    return Tree(window: window.window, content: content, tabBarButton: tabBarButton, homeButton: homeButton)
  }

  private func anchor(_ view: UIView, in window: UIWindow) throws -> TargetAnchor {
    let frame = view.convert(view.bounds, to: window)
    let resolver = AnchorResolver(tags: TagRegistry(), screens: screens)
    guard case let .anchor(anchor) = resolver.tapEvidence(in: window, at: CGPoint(x: frame.midX, y: frame.midY)) else {
      XCTFail("expected an anchor")
      throw XCTSkip("no anchor")
    }
    return anchor
  }

  private func report(_ focused: String) {
    TugboatAdapters.reportNavigation(factsJSON: "[]", seedsJSON: "[]", focusedRoute: focused, routePathsJSON: paths)
  }

  func testATabBarTapIsRootedAtTheEnclosingRouteAndHasOneFingerprintOnEveryTab() throws {
    let tree = makeTree(markers: true)
    report("Tabs/Home")
    let onHome = try anchor(tree.tabBarButton, in: tree.window)
    report("Tabs/Feed")
    let onFeed = try anchor(tree.tabBarButton, in: tree.window)
    XCTAssertEqual(onHome.routeKey, "Tabs")
    XCTAssertEqual(onFeed.routeKey, "Tabs")
    XCTAssertEqual(onHome.fingerprint, onFeed.fingerprint)
    XCTAssertEqual(onHome.confidence, .medium)
    XCTAssertEqual(onHome.canonicalPath, "Pressable#tab-feed")
  }

  func testAControlInsideAScreenIsRootedAtThatScreen() throws {
    let tree = makeTree(markers: true)
    report("Tabs/Feed")
    let buy = try anchor(tree.homeButton, in: tree.window)
    XCTAssertEqual(buy.routeKey, "Tabs/Home")
    XCTAssertEqual(buy.canonicalPath, "Pressable#buy")
  }

  func testTheFocusedRouteIsTheFallbackWithoutAMarkerOrForAnUnknownKey() throws {
    let unmarked = makeTree(markers: false)
    report("Tabs/Home")
    XCTAssertEqual(try anchor(unmarked.tabBarButton, in: unmarked.window).routeKey, "Tabs/Home")
    hosted?.close()

    let marked = makeTree(markers: true)
    TugboatAdapters.reportNavigation(
      factsJSON: "[]", seedsJSON: "[]", focusedRoute: "Tabs/Home", routePathsJSON: "{\"other\":\"Other\"}")
    XCTAssertEqual(try anchor(marked.tabBarButton, in: marked.window).routeKey, "Tabs/Home")

    // A report without the map (an older adapter) roots everything at the focused route.
    TugboatAdapters.reportNavigation(factsJSON: "[]", seedsJSON: "[]", focusedRoute: "Tabs/Feed")
    XCTAssertEqual(try anchor(marked.tabBarButton, in: marked.window).routeKey, "Tabs/Feed")
  }

  func testTheMarkerIsNeitherASegmentNorAKeptView() throws {
    report("Tabs/Home")
    let marked = makeTree(markers: true)
    let withMarkers = try anchor(marked.homeButton, in: marked.window)
    hosted?.close()
    let unmarked = makeTree(markers: false)
    let without = try anchor(unmarked.homeButton, in: unmarked.window)
    XCTAssertEqual(withMarkers.canonicalPath, without.canonicalPath)
    XCTAssertEqual(withMarkers.canonicalPath, "Pressable#buy")
  }

  func testRouteKeyOfReadsOnlyMarkersOfReactNativeViews() {
    let marker = FakeRNView(frame: .zero)
    marker.nativeId = "tugboat-route:abc"
    XCTAssertEqual(ReactNativeViews.routeKey(of: marker), "abc")
    marker.nativeId = "tugboat-route:"
    XCTAssertNil(ReactNativeViews.routeKey(of: marker))
    marker.nativeId = "other"
    XCTAssertNil(ReactNativeViews.routeKey(of: marker))
    XCTAssertNil(ReactNativeViews.routeKey(of: UIView()))
  }

  func testRoutePathsAreForgottenOnClear() {
    report("Tabs/Home")
    XCTAssertEqual(HostNavigation.shared.routePath(forKey: "tabs-route"), "Tabs")
    TugboatAdapters.clearHostNavigation()
    XCTAssertNil(HostNavigation.shared.routePath(forKey: "tabs-route"))
    TugboatAdapters.reportNavigation(factsJSON: "[]", seedsJSON: "[]", focusedRoute: "Tabs", routePathsJSON: "nope")
    XCTAssertNil(HostNavigation.shared.routePath(forKey: "tabs-route"))
  }

  // MARK: The marker as an ordinal scope

  /// Tabs (marker) > [Home screen (marker) with `screenPressables` unnamed Pressables, two unnamed tab buttons].
  private func makeUnnamedTabs(screenPressables: Int, markers: Bool = true) -> (window: UIWindow, buttons: [UIView]) {
    var buttons: [UIView] = []
    let controller = UIViewController()
    controller.view.backgroundColor = .white
    let tabs = rn(in: controller.view, CGRect(x: 0, y: 0, width: 390, height: 844), marker: markers ? "tabs-route" : nil)
    let screen = rn(in: tabs, CGRect(x: 0, y: 0, width: 390, height: 500), marker: markers ? "home-key" : nil)
    for index in 0..<screenPressables {
      _ = rn(in: screen, CGRect(x: 0, y: CGFloat(index) * 60, width: 200, height: 50), accessible: true)
    }
    for index in 0..<2 {
      buttons.append(rn(in: tabs, CGRect(x: CGFloat(index) * 150, y: 700, width: 100, height: 50), accessible: true))
    }
    let window = HostedWindow(controller: controller)
    hosted?.close()
    hosted = window
    return (window.window, buttons)
  }

  func testUnnamedTabButtonsKeepOneFingerprintEachOnEveryTabAndNoTwoShareOne() throws {
    // The reviewer's table: the focused screen holds one, none or three unnamed Pressables; two unnamed tab buttons.
    var fingerprints: [String] = []
    for count in [1, 0, 3] {
      let tree = makeUnnamedTabs(screenPressables: count)
      report(count == 1 ? "Tabs/Home" : "Tabs/Feed")
      let home = try anchor(tree.buttons[0], in: tree.window)
      let feed = try anchor(tree.buttons[1], in: tree.window)
      XCTAssertEqual(home.canonicalPath, "Pressable#0")
      XCTAssertEqual(feed.canonicalPath, "Pressable#1")
      XCTAssertEqual(home.routeKey, "Tabs")
      fingerprints += [home.fingerprint, feed.fingerprint]
    }
    XCTAssertEqual(Set(fingerprints).count, 2)
    XCTAssertEqual(fingerprints[0], fingerprints[2])
    XCTAssertEqual(fingerprints[1], fingerprints[3])
    XCTAssertNotEqual(fingerprints[0], fingerprints[1])
  }

  func testWithoutMarkersTheSamePressablesCountTogether() throws {
    let tree = makeUnnamedTabs(screenPressables: 1, markers: false)
    report("Tabs/Home")
    XCTAssertEqual(try anchor(tree.buttons[0], in: tree.window).canonicalPath, "Pressable#1")
    XCTAssertEqual(try anchor(tree.buttons[1], in: tree.window).canonicalPath, "Pressable#2")
  }

  func testAMarkerWhoseKeyIsUnreportedStillScopesOrdinals() throws {
    let tree = makeUnnamedTabs(screenPressables: 2)
    TugboatAdapters.reportNavigation(
      factsJSON: "[]", seedsJSON: "[]", focusedRoute: "Tabs/Home", routePathsJSON: "{\"tabs-route\":\"Tabs\"}")
    XCTAssertEqual(try anchor(tree.buttons[0], in: tree.window).canonicalPath, "Pressable#0")
  }

  private func build(_ node: [String: Any], in parent: UIView, frame: CGRect, taps: inout [UIView]) {
    let marker = node["marker"] as? String
    let id = node["testID"] as? String
    let view = rn(in: parent, frame, id: id, marker: marker, accessible: node["role"] as? String == "Pressable")
    if node["tap"] as? Bool == true { taps.append(view) }
    let children = node["children"] as? [[String: Any]] ?? []
    let height = max(frame.height / CGFloat(max(children.count, 1)), 4)
    for (index, child) in children.enumerated() {
      build(child, in: view, frame: CGRect(x: 0, y: CGFloat(index) * height, width: frame.width, height: height), taps: &taps)
    }
  }

  func testTheSharedRouteMarkerFixtureGivesTheSamePathsAsTheAndroidHost() throws {
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("conformance/fingerprint/react_native_route_marker/scope.json")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let cases = try XCTUnwrap(object["cases"] as? [[String: Any]])
    XCTAssertGreaterThanOrEqual(cases.count, 8)
    report("Tabs/Home")
    for entry in cases {
      let name = try XCTUnwrap(entry["name"] as? String)
      let tree = try XCTUnwrap(entry["tree"] as? [String: Any])
      var taps: [UIView] = []
      let controller = UIViewController()
      controller.view.backgroundColor = .white
      // The root of the tree is the route root: not in the path.
      build(tree, in: controller.view, frame: CGRect(x: 0, y: 0, width: 390, height: 844), taps: &taps)
      hosted?.close()
      let window = HostedWindow(controller: controller)
      hosted = window
      XCTAssertEqual(taps.count, 1, name)
      guard let target = taps.first else { continue }
      XCTAssertEqual(try anchor(target, in: window.window).canonicalPath, entry["path"] as? String, name)
    }
  }

  func testAControlUnderAnOuterMarkerWithNoInnerMarkerIsRootedAtTheOuterRoute() throws {
    // Partial adoption (`screenLayout` on the Stack only): the tab screens have no marker of their own, so
    // everything inside them is rooted at `Tabs`, not `Tabs/Home`. README: set it on every navigator.
    let controller = UIViewController()
    controller.view.backgroundColor = .white
    let tabs = rn(in: controller.view, CGRect(x: 0, y: 0, width: 390, height: 844), marker: "tabs-route")
    let home = rn(in: tabs, CGRect(x: 0, y: 0, width: 390, height: 700))
    let buy = rn(in: home, CGRect(x: 20, y: 100, width: 200, height: 50), id: "buy", accessible: true)
    let tabBarButton = rn(in: tabs, CGRect(x: 20, y: 760, width: 100, height: 50), id: "tab-feed", accessible: true)
    let window = HostedWindow(controller: controller)
    hosted = window
    report("Tabs/Home")
    XCTAssertEqual(try anchor(buy, in: window.window).routeKey, "Tabs")
    XCTAssertEqual(try anchor(tabBarButton, in: window.window).routeKey, "Tabs")
  }

  func testALeavingNestedScreenIsRootedAtTheNextKnownMarkerUp() throws {
    // An unknown key is skipped and the walk goes on to the next marker above, not to the focused route.
    let controller = UIViewController()
    controller.view.backgroundColor = .white
    let outer = rn(in: controller.view, CGRect(x: 0, y: 0, width: 390, height: 844), marker: "tabs-route")
    let stale = rn(in: outer, CGRect(x: 0, y: 0, width: 390, height: 700), marker: "gone-key")
    let inner = rn(in: stale, CGRect(x: 20, y: 100, width: 200, height: 50), id: "x", accessible: true)
    let window = HostedWindow(controller: controller)
    hosted = window
    report("Tabs/Feed")
    XCTAssertEqual(try anchor(inner, in: window.window).routeKey, "Tabs")
  }
}
#endif
