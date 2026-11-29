#if canImport(UIKit)
import UIKit
import XCTest

@_spi(TugboatAdapters) @testable import Tugboat

/// BLE-738: a tap is rooted at the nearest screen marker above the hit view (`Tugboat.screenLayout`: a
/// `nativeID` `tugboat-route:<route key>`), so a tab bar keeps the route that encloses it on every tab.
/// The marker is transparent to the path grammar: no segment, no kept view.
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
}
#endif
