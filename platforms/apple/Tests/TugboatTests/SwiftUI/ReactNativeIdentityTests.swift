#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest

@_spi(TugboatAdapters) @testable import Tugboat

// Stand-ins for React Native's Fabric component views, matched by class name as the host does.
@objc(RCTViewComponentView) class FakeRNView: UIView {
  /// `RCTViewComponentView.nativeId`: the `nativeID` prop.
  @objc var nativeId: String?
  override required init(frame: CGRect) { super.init(frame: frame) }
  required init?(coder: NSCoder) { fatalError() }
}
@objc(RCTParagraphComponentView) class FakeRNParagraph: FakeRNView {
  override var isAccessibilityElement: Bool {
    get { true }
    set {}
  }
}
@objc(RCTImageComponentView) class FakeRNImage: FakeRNView {}
@objc(RCTSwitchComponentView) class FakeRNSwitch: FakeRNView {
  var contentView: UIView?
  @objc func accessibilityElement() -> NSObject { contentView ?? self }
}
@objc(RCTTextInputComponentView) class FakeRNTextInput: FakeRNView {
  var field: UIView?
  @objc func accessibilityElement() -> NSObject { field ?? self }
}
@objc(RCTScrollViewComponentView) class FakeRNScroll: FakeRNView {}
@objc(RCTSafeAreaViewComponentView) class FakeRNSafeArea: FakeRNView {}
/// The React Native module's `<Tugboat.Sensitive>` view: a mask, matched by class name.
@objc(TugboatSensitiveViewComponentView) class FakeRNSensitive: FakeRNView {}
/// A navigation bar button on iOS 27: a SwiftUI hosting view that is not a React Native view.
final class FakeBarButtonHostingView: UIView {}
/// A zero-size container that still passes touches to its subviews, as iOS 27's `_UIInheritedView` does.
final class FakeZeroSizeContainer: UIView {
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    for view in subviews.reversed() {
      if let hit = view.hitTest(view.convert(point, from: self), with: event) { return hit }
    }
    return nil
  }
}

/// The React Native path grammar on iOS, with the worked examples of the design note as cases.
final class ReactNativeIdentityTests: XCTestCase {
  private var hosted: HostedWindow?
  private let screens = ScreenTracker.shared
  private var root = UIView()

  override func setUp() {
    super.setUp()
    screens.reset()
    TugboatAdapters.setReactNativeIdentity(testIdInPath: true)
  }

  override func tearDown() {
    TugboatAdapters.setReactNativeIdentity(testIdInPath: nil)
    hosted?.close()
    hosted = nil
    screens.reset()
    super.tearDown()
  }

  // MARK: Builders

  private func makeWindow(_ build: (UIView) -> Void) -> UIWindow {
    let controller = UIViewController()
    controller.view.backgroundColor = .white
    root = controller.view
    build(controller.view)
    let window = HostedWindow(controller: controller)
    hosted = window
    return window.window
  }

  @discardableResult
  private func rn<V: FakeRNView>(
    _ type: V.Type = V.self, in parent: UIView, _ frame: CGRect, id: String? = nil, accessible: Bool = false
  ) -> V {
    let view = V(frame: frame)
    view.backgroundColor = .lightGray
    if !(view is FakeRNParagraph) { view.isAccessibilityElement = accessible }
    view.accessibilityIdentifier = id
    parent.addSubview(view)
    return view
  }

  private func plain(in parent: UIView, _ frame: CGRect, as type: UIView.Type = UIView.self) -> UIView {
    let view = type.init(frame: frame)
    parent.addSubview(view)
    return view
  }

  private func tap(_ view: UIView, in window: UIWindow, route: String? = "Home") -> TapEvidence {
    if let route = route { TugboatAdapters.setScreen(name: route, instanceId: route) }
    let frame = view.convert(view.bounds, to: window)
    let resolver = AnchorResolver(tags: TagRegistry(), screens: screens)
    return resolver.tapEvidence(in: window, at: CGPoint(x: frame.midX, y: frame.midY))
  }

  private func anchor(_ view: UIView, in window: UIWindow, route: String? = "Home", file: StaticString = #filePath, line: UInt = #line) throws -> TargetAnchor {
    guard case let .anchor(anchor) = tap(view, in: window, route: route) else {
      XCTFail("expected an anchor", file: file, line: line)
      throw XCTSkip("no anchor")
    }
    return anchor
  }

  private func scrollAnchor(_ view: UIView, in window: UIWindow, file: StaticString = #filePath, line: UInt = #line) throws -> TargetAnchor {
    TugboatAdapters.setScreen(name: "Home", instanceId: "Home")
    let resolver = AnchorResolver(tags: TagRegistry(), screens: screens)
    guard let anchor = resolver.anchor(for: view, in: window) else {
      XCTFail("expected an anchor", file: file, line: line)
      throw XCTSkip("no anchor")
    }
    return anchor
  }

  // MARK: Worked examples

  func testPressableWithTestIDHoldingTextTapOnTheLabel() throws {
    var label: UIView!
    let window = makeWindow { root in
      let save = rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50), id: "save", accessible: true)
      label = rn(FakeRNParagraph.self, in: save, CGRect(x: 10, y: 10, width: 100, height: 30))
      _ = plain(in: label, CGRect(x: 0, y: 0, width: 100, height: 30))  // the paragraph's text view
    }
    let result = try anchor(label, in: window)
    XCTAssertEqual(result.canonicalPath, "Pressable#save")
    XCTAssertEqual(result.confidence, .medium)
    XCTAssertEqual(result.tag, "save")
    XCTAssertTrue(result.json.json.contains("\"toolkit\":\"react-native\""), result.json.json)
    XCTAssertEqual(result.routeKey, "Home")
  }

  func testAnUnnamedPressableBesideANamedOneIsOrdinalZero() throws {
    var other: UIView!
    let window = makeWindow { root in
      rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50), id: "save", accessible: true)
      other = rn(in: root, CGRect(x: 20, y: 200, width: 200, height: 50), accessible: true)
    }
    let result = try anchor(other, in: window)
    XCTAssertEqual(result.canonicalPath, "Pressable#0")
    XCTAssertEqual(result.confidence, .low)
    XCTAssertNil(result.tag)
  }

  func testUnhintedListRowsCountAmongAttachedRowsUnderTheTransparentScrollViews() throws {
    var rows: [UIView] = []
    let window = makeWindow { root in
      let list = rn(FakeRNScroll.self, in: root, CGRect(x: 0, y: 0, width: 390, height: 800))
      let enhanced = plain(in: list, list.bounds, as: UIScrollView.self)  // RCTEnhancedScrollView
      let container = plain(in: enhanced, CGRect(x: 0, y: 0, width: 390, height: 2000))
      for index in 0..<4 {
        rows.append(rn(in: container, CGRect(x: 0, y: CGFloat(index) * 100, width: 390, height: 90), accessible: true))
      }
    }
    let third = try anchor(rows[2], in: window)
    XCTAssertEqual(third.canonicalPath, "Scrollable#0/Pressable#2")
    XCTAssertEqual(third.confidence, .low)
  }

  // MARK: List rows (BLE-729)

  /// Builds a fixture node as React Native's views: the children are stacked top to bottom inside the parent.
  private func build(_ node: [String: Any], in parent: UIView, frame: CGRect, taps: inout [UIView]) {
    let role = node["role"] as? String
    let id = node["testID"] as? String
    let view: UIView
    switch role {
    case "Scrollable": view = rn(FakeRNScroll.self, in: parent, frame, id: id)
    case "Text": view = rn(FakeRNParagraph.self, in: parent, frame, id: id)
    case "Pressable": view = rn(in: parent, frame, id: id, accessible: true)
    default: view = rn(in: parent, frame, id: id)
    }
    if let item = node["item"] as? Int { TugboatAdapters.setListItemIndex(item, on: view) }
    if node["tap"] as? Bool == true { taps.append(view) }
    let children = node["children"] as? [[String: Any]] ?? []
    let height = max(frame.height / CGFloat(max(children.count, 1)), 4)
    for (index, child) in children.enumerated() {
      let childFrame = CGRect(x: 0, y: CGFloat(index) * height, width: frame.width, height: height)
      build(child, in: view, frame: childFrame, taps: &taps)
    }
  }

  func testTheSharedListRowFixtureGivesTheSamePathsAsTheAndroidHost() throws {
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("conformance/fingerprint/react_native_list_item/rows.json")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let cases = try XCTUnwrap(object["cases"] as? [[String: Any]])
    XCTAssertGreaterThanOrEqual(cases.count, 8)
    for entry in cases {
      let name = try XCTUnwrap(entry["name"] as? String)
      let tree = try XCTUnwrap(entry["tree"] as? [String: Any])
      var taps: [UIView] = []
      hosted?.close()
      let window = makeWindow { root in
        // The root of the tree is the route root: not in the path.
        let children = tree["children"] as? [[String: Any]] ?? []
        let height = max(root.bounds.height / CGFloat(max(children.count, 1)), 4)
        for (index, child) in children.enumerated() {
          let frame = CGRect(x: 0, y: CGFloat(index) * height, width: root.bounds.width, height: height)
          build(child, in: root, frame: frame, taps: &taps)
        }
      }
      XCTAssertEqual(taps.count, 1, name)
      guard let target = taps.first else { continue }
      let result = try anchor(target, in: window)
      XCTAssertEqual(result.canonicalPath, entry["path"] as? String, name)
      XCTAssertEqual(result.confidence.wire, entry["confidence"] as? String, name)
    }
  }

  func testAHintedRowKeepsItsPathWhenTheAttachedRowsChangeAndAnUnhintedOneDoesNot() throws {
    func path(rows range: Range<Int>, tapping index: Int, hinted: Bool) throws -> String? {
      var tapped: UIView!
      hosted?.close()
      let window = makeWindow { root in
        let list = rn(FakeRNScroll.self, in: root, CGRect(x: 0, y: 0, width: 390, height: 800))
        let container = rn(in: list, CGRect(x: 0, y: 0, width: 390, height: 2000))
        for (position, row) in range.enumerated() {
          let view = rn(
            in: container, CGRect(x: 0, y: CGFloat(position) * 100, width: 390, height: 90), id: "like", accessible: true)
          if hinted { TugboatAdapters.setListItemIndex(row, on: view) }
          if row == index { tapped = view }
        }
      }
      return try anchor(tapped, in: window).canonicalPath
    }
    XCTAssertEqual(try path(rows: 0..<3, tapping: 2, hinted: false), "Scrollable#0/Pressable#like#2")
    XCTAssertEqual(try path(rows: 2..<5, tapping: 2, hinted: false), "Scrollable#0/Pressable#like")
    XCTAssertEqual(try path(rows: 0..<3, tapping: 2, hinted: true), "Scrollable#0/[item:2]")
    XCTAssertEqual(try path(rows: 2..<5, tapping: 2, hinted: true), "Scrollable#0/[item:2]")
  }

  func testTheHintIsClearedByNilOrANegativeIndexAndAHintedWrapperIsNoTarget() throws {
    var wrapper: UIView!
    let window = makeWindow { root in
      wrapper = rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50))
    }
    TugboatAdapters.setListItemIndex(4, on: wrapper)
    XCTAssertEqual(HostViewSeams.listItemIndex(of: wrapper), 4)
    // A tap on a row's empty area has no target; the wrapper is a segment, never a target.
    if case .anchor = tap(wrapper, in: window) { XCTFail("a hinted row wrapper is no target") }
    TugboatAdapters.setListItemIndex(-1, on: wrapper)
    XCTAssertNil(HostViewSeams.listItemIndex(of: wrapper))
    TugboatAdapters.setListItemIndex(4, on: wrapper)
    TugboatAdapters.setListItemIndex(nil, on: wrapper)
    XCTAssertNil(HostViewSeams.listItemIndex(of: wrapper))
  }

  func testANamedListRowWrapperIsNoTargetAndATapOnItsEmptyAreaResolvesToTheNearestKeptAncestor() throws {
    var wrapper: UIView!
    let window = makeWindow { root in
      let list = rn(FakeRNScroll.self, in: root, CGRect(x: 0, y: 0, width: 390, height: 800))
      let container = rn(in: list, CGRect(x: 0, y: 0, width: 390, height: 2000))
      // `Tugboat.ListItem testID="row"`: a named wrapper holding nothing actionable.
      wrapper = rn(in: container, CGRect(x: 0, y: 0, width: 390, height: 90), id: "row")
    }
    TugboatAdapters.setListItemIndex(13, on: wrapper)
    guard case .anchor(let result) = tap(wrapper, in: window) else { return XCTFail("a tap on the wrapper has no anchor") }
    XCTAssertEqual(result.canonicalPath, "Scrollable#0")
    XCTAssertEqual(result.confidence, .low)
  }

  func testModalPresentedOverTheRootStartsWithTheWindowSegment() throws {
    var close: UIView!
    let window = makeWindow { root in
      rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50), id: "open", accessible: true)
    }
    let presented = UIViewController()  // RCTFabricModalHostViewController: its root view is untagged
    close = rn(in: presented.view, CGRect(x: 20, y: 300, width: 200, height: 50), id: "close", accessible: true)
    presented.modalPresentationStyle = .fullScreen
    window.makeKeyAndVisible()
    window.rootViewController?.present(presented, animated: false)
    // As in `TugboatScreenTests`: a package test host with no connected window scene never presents.
    guard hosted?.wait(timeout: 3, until: { close.window != nil }) == true else {
      throw XCTSkip("This test host does not present view controllers (no connected window scene); the modal check runs on the example app.")
    }
    let result = try anchor(close, in: window)
    XCTAssertEqual(result.canonicalPath, "Window#modal/Pressable#close")
    XCTAssertEqual(result.confidence, .medium)
    // The screen below keeps its own path: no collision with the first kept view of the modal.
  }

  func testATargetInAnotherWindowStartsWithTheWindowSegment() throws {
    var close: UIView!
    _ = makeWindow { root in
      rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50), id: "open", accessible: true)
    }
    let controller = UIViewController()
    close = rn(in: controller.view, CGRect(x: 20, y: 300, width: 200, height: 50), id: "close", accessible: true)
    let overlay = HostedWindow(controller: controller)
    overlay.window.windowLevel = .alert + 1
    defer { overlay.close() }
    let result = try anchor(close, in: overlay.window)
    XCTAssertEqual(result.canonicalPath, "Window#modal/Pressable#close")
  }

  func testPressableHoldingATextInputTapOnTheNativeField() throws {
    var field: UIView!
    let window = makeWindow { root in
      let wrapper = rn(in: root, CGRect(x: 20, y: 100, width: 300, height: 60), accessible: true)
      let input = rn(FakeRNTextInput.self, in: wrapper, CGRect(x: 0, y: 0, width: 300, height: 60))
      field = plain(in: input, input.bounds, as: UITextField.self)  // RCTUITextField, untagged
      field.accessibilityIdentifier = "email"
      input.field = field
    }
    let result = try anchor(field, in: window)
    XCTAssertEqual(result.canonicalPath, "Pressable#0/TextInput#email")
    XCTAssertEqual(result.confidence, .medium)
    XCTAssertEqual(result.role, "textField")
    XCTAssertEqual(result.tag, "email")
  }

  func testUnusableTestIDsAreAbsent() throws {
    var seven: UIView!
    var uuid: UIView!
    let window = makeWindow { root in
      seven = rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50), id: "7", accessible: true)
      uuid = rn(in: root, CGRect(x: 20, y: 200, width: 200, height: 50), id: "550e8400-e29b-41d4-a716-446655440000", accessible: true)
    }
    let first = try anchor(seven, in: window)
    let second = try anchor(uuid, in: window)
    XCTAssertEqual([first.canonicalPath, second.canonicalPath], ["Pressable#0", "Pressable#1"])
    XCTAssertEqual([first.tag, second.tag].compactMap { $0 }, [])
    XCTAssertEqual(first.confidence, .low)
    XCTAssertNotEqual(first.fingerprint, second.fingerprint)
  }

  // MARK: Rules

  func testTargetIsTheNearestPressableNotTheTextInsideIt() throws {
    var text: UIView!
    let window = makeWindow { root in
      let card = rn(in: root, CGRect(x: 20, y: 100, width: 300, height: 100), id: "card")  // plain View, usable testID: kept
      let button = rn(in: card, CGRect(x: 10, y: 10, width: 200, height: 60), accessible: true)
      text = rn(FakeRNParagraph.self, in: button, CGRect(x: 0, y: 0, width: 100, height: 30))
    }
    let result = try anchor(text, in: window)
    XCTAssertEqual(result.canonicalPath, "View#card/Pressable#0")
    XCTAssertEqual(result.confidence, .low, "the target has no testID of its own")
    XCTAssertEqual(result.tag, "card", "the alias is the nearest usable testID at or above")
  }

  func testWithoutAPressableTheNearestKeptViewIsTheTarget() throws {
    var lone: UIView!
    var named: UIView!
    var untouched: UIView!
    let window = makeWindow { root in
      lone = rn(FakeRNParagraph.self, in: root, CGRect(x: 20, y: 100, width: 200, height: 40))
      let card = rn(in: root, CGRect(x: 20, y: 200, width: 200, height: 80), id: "card")
      named = plain(in: card, CGRect(x: 5, y: 5, width: 50, height: 50))
      untouched = rn(in: root, CGRect(x: 20, y: 400, width: 200, height: 80))
    }
    XCTAssertEqual(try anchor(lone, in: window).canonicalPath, "Text#0")
    XCTAssertEqual(try anchor(named, in: window).canonicalPath, "View#card")
    guard case let .failed(reason) = tap(untouched, in: window) else { return XCTFail("a plain view is no target") }
    XCTAssertEqual(reason, .noActionableCandidate)
  }

  func testNamedRepeatsAndUnnamedSiblingsKeepSeparateOrdinals() throws {
    var views: [UIView] = []
    let window = makeWindow { root in
      for (index, id) in ["tab", nil, "tab", nil, "tab"].enumerated() {
        views.append(rn(in: root, CGRect(x: 20, y: CGFloat(60 + index * 70), width: 200, height: 50), id: id, accessible: true))
      }
    }
    let paths = try views.map { try anchor($0, in: window).canonicalPath }
    XCTAssertEqual(paths, ["Pressable#tab", "Pressable#0", "Pressable#tab#1", "Pressable#1", "Pressable#tab#2"])
  }

  func testTestIdInPathOffTreatsEveryTestIDAsAbsent() throws {
    TugboatAdapters.setReactNativeIdentity(testIdInPath: false)
    var button: UIView!
    var inner: UIView!
    let window = makeWindow { root in
      let card = rn(in: root, CGRect(x: 20, y: 100, width: 300, height: 100), id: "card")
      button = rn(in: card, CGRect(x: 10, y: 10, width: 200, height: 60), id: "save", accessible: true)
      inner = rn(in: button, CGRect(x: 0, y: 0, width: 50, height: 20), id: "icon")
    }
    let result = try anchor(inner, in: window)
    XCTAssertEqual(result.canonicalPath, "Pressable#0", "the named View collapses; it does not become View#0")
    XCTAssertNil(result.tag)
    XCTAssertNil(result.tagFingerprint)
    XCTAssertEqual(result.confidence, .low)
  }

  func testSwitchAndImageInternalsAreTransparent() throws {
    var control: UIView!
    var picture: UIView!
    let window = makeWindow { root in
      let toggle = rn(FakeRNSwitch.self, in: root, CGRect(x: 20, y: 100, width: 60, height: 40))
      control = plain(in: toggle, toggle.bounds, as: UISwitch.self)
      control.accessibilityIdentifier = "dark-mode"
      toggle.contentView = control
      let image = rn(FakeRNImage.self, in: root, CGRect(x: 20, y: 200, width: 100, height: 100))
      picture = plain(in: image, image.bounds, as: UIImageView.self)
    }
    let toggled = try anchor(control, in: window)
    XCTAssertEqual(toggled.canonicalPath, "Switch#dark-mode")
    XCTAssertEqual(toggled.role, "switch")
    XCTAssertEqual(try anchor(picture, in: window).canonicalPath, "Image#0")
  }

  func testAViewThatIsNotReactNativeKeepsItsHostToken() throws {
    var back: UIView!
    let window = makeWindow { root in
      let bar = rn(FakeRNSafeArea.self, in: root, CGRect(x: 0, y: 0, width: 390, height: 60))
      back = plain(in: bar, CGRect(x: 10, y: 10, width: 44, height: 44), as: UIButton.self)
    }
    let result = try anchor(back, in: window)
    XCTAssertEqual(result.canonicalPath, "Control#0")
    XCTAssertEqual(result.role, "button")
  }

  // MARK: Scroll anchors and native chrome

  func testAScrollAnchorIsTheScrollViewEvenUnderAnAccessiblePressable() throws {
    var enhanced: UIView!
    let window = makeWindow { root in
      let card = rn(in: root, CGRect(x: 0, y: 0, width: 390, height: 800), id: "card", accessible: true)
      let list = rn(FakeRNScroll.self, in: card, CGRect(x: 0, y: 0, width: 390, height: 800))
      enhanced = plain(in: list, list.bounds, as: UIScrollView.self)  // RCTEnhancedScrollView
    }
    let result = try scrollAnchor(enhanced, in: window)
    XCTAssertEqual(result.canonicalPath, "Pressable#card/Scrollable#0")
    XCTAssertEqual(result.role, "scrollable")
    XCTAssertEqual(result.actions, ["scroll"])
    XCTAssertNil(result.enabled)
    // A tap on the same scroll view still resolves to the Pressable above it.
    let tapped = try anchor(enhanced, in: window)
    XCTAssertEqual(tapped.canonicalPath, "Pressable#card")
    XCTAssertEqual(tapped.role, "button")
  }

  func testAFlatListScrollAnchorEndsAtTheList() throws {
    var enhanced: UIView!
    let window = makeWindow { root in
      let list = rn(FakeRNScroll.self, in: root, CGRect(x: 0, y: 0, width: 390, height: 800), id: "feed")
      enhanced = plain(in: list, list.bounds, as: UIScrollView.self)
      let container = plain(in: enhanced, CGRect(x: 0, y: 0, width: 390, height: 2000))
      for index in 0..<3 {
        rn(in: container, CGRect(x: 0, y: CGFloat(index) * 100, width: 390, height: 90), accessible: true)
      }
    }
    let result = try scrollAnchor(enhanced, in: window)
    XCTAssertEqual(result.canonicalPath, "Scrollable#feed")
    XCTAssertEqual(result.role, "scrollable")
    XCTAssertEqual(result.tag, "feed")
    XCTAssertEqual(result.confidence, .medium)
    // Anchoring the Scrollable component itself gives the same anchor.
    XCTAssertEqual(try scrollAnchor(enhanced.superview!, in: window).canonicalPath, "Scrollable#feed")
  }

  // MARK: Scroll facts (BLE-685)

  /// Moves `scroll` the way a drag that already ended would, and returns the facts the observer sent.
  private func scrollFacts(
    of scroll: UIScrollView, to offset: CGPoint, observer: ScrollObserver, clock: ManualClock,
    sent: () -> [AdapterFact]
  ) -> [AdapterFact] {
    let before = sent().count
    scroll.contentOffset = offset
    clock.advance(ms: 16)
    observer.onFrame()
    clock.advance(ms: 200)
    observer.onFrame()  // idle: the scroll ends
    return Array(sent()[before...])
  }

  /// A `ScrollObserver` whose start anchors come from the real resolver, as the adapter wires it.
  private func scrollObserver(
    in window: UIWindow, clock: ManualClock, sink: @escaping (AdapterFact) -> Void
  ) -> ScrollObserver {
    TugboatAdapters.setScreen(name: "Home", instanceId: "Home")
    let resolver = AnchorResolver(tags: TagRegistry(), screens: screens)
    return ScrollObserver(
      clock: FactClock(clock: clock), anchorFor: { resolver.anchor(for: $0, in: window) }, emit: sink, requestFrame: {})
  }

  private func scrollable(
    in parent: UIView, _ frame: CGRect, content: CGSize, id: String? = nil
  ) -> (component: UIView, scroll: UIScrollView) {
    let component = rn(FakeRNScroll.self, in: parent, frame, id: id)
    let enhanced = plain(in: component, component.bounds, as: UIScrollView.self) as! UIScrollView  // RCTEnhancedScrollView
    enhanced.contentInsetAdjustmentBehavior = .never
    enhanced.contentSize = content
    return (component, enhanced)
  }

  func testAVerticalListAndAHorizontalCarouselSendTheSameFactShapeWithTheScrollableToken() throws {
    var list: UIScrollView!
    var carousel: UIScrollView!
    let window = makeWindow { root in
      list = scrollable(in: root, CGRect(x: 0, y: 0, width: 390, height: 300), content: CGSize(width: 390, height: 4000)).scroll
      carousel = scrollable(in: root, CGRect(x: 0, y: 320, width: 390, height: 100), content: CGSize(width: 3000, height: 100)).scroll
    }
    let clock = ManualClock()
    var facts: [AdapterFact] = []
    let observer = scrollObserver(in: window, clock: clock) { facts.append($0) }
    observer.discover(in: window)
    defer { observer.stop() }

    let vertical = scrollFacts(of: list, to: CGPoint(x: 0, y: 200), observer: observer, clock: clock) { facts }
    XCTAssertEqual(vertical.map { $0.decodedInput["phase"] as? String }, ["start", "update", "end"])
    let start = vertical[0].decodedInput
    XCTAssertEqual(start["axis"] as? String, "vertical")
    XCTAssertEqual(start["offset"] as? Double, 0)
    XCTAssertEqual(start["maxScrollExtent"] as? Double, 3700)
    XCTAssertEqual((start["anchor"] as? [String: Any])?["canonicalPath"] as? String, "Scrollable#0")
    XCTAssertNil(vertical[1].decodedInput["anchor"], "anchor on start only")

    let horizontal = scrollFacts(of: carousel, to: CGPoint(x: 250, y: 0), observer: observer, clock: clock) { facts }
    XCTAssertEqual(horizontal.map { $0.decodedInput["phase"] as? String }, ["start", "update", "end"])
    let carouselStart = horizontal[0].decodedInput
    XCTAssertEqual(carouselStart["axis"] as? String, "horizontal")
    XCTAssertEqual(carouselStart["maxScrollExtent"] as? Double, 2610)
    // The same token as the vertical list: a carousel matches Android's, which has no horizontal token. The index counts both.
    XCTAssertEqual((carouselStart["anchor"] as? [String: Any])?["canonicalPath"] as? String, "Scrollable#1")
    XCTAssertEqual((carouselStart["anchor"] as? [String: Any])?["role"] as? String, "scrollable")
    XCTAssertEqual(
      Set(facts.compactMap { $0.decodedInput["scrollableId"] as? String }).count, 2, "one scrollableId per scroll view")
  }

  func testANestedScrollerHasItsOwnFactsAndAPathThatNamesBoth() throws {
    var pager: UIScrollView!
    var page: UIScrollView!
    let window = makeWindow { root in
      let outer = scrollable(in: root, CGRect(x: 0, y: 0, width: 390, height: 300), content: CGSize(width: 1170, height: 300), id: "pager")
      pager = outer.scroll
      let container = plain(in: pager, CGRect(x: 0, y: 0, width: 1170, height: 300))
      page = scrollable(in: container, CGRect(x: 0, y: 0, width: 390, height: 300), content: CGSize(width: 390, height: 2000), id: "page-0").scroll
    }
    let clock = ManualClock()
    var facts: [AdapterFact] = []
    let observer = scrollObserver(in: window, clock: clock) { facts.append($0) }
    observer.discover(in: window)
    defer { observer.stop() }
    XCTAssertEqual(observer.observedCount, 2)

    let inner = scrollFacts(of: page, to: CGPoint(x: 0, y: 150), observer: observer, clock: clock) { facts }
    let outerFacts = scrollFacts(of: pager, to: CGPoint(x: 390, y: 0), observer: observer, clock: clock) { facts }

    XCTAssertEqual((inner[0].decodedInput["anchor"] as? [String: Any])?["canonicalPath"] as? String, "Scrollable#pager/Scrollable#page-0")
    XCTAssertEqual(inner[0].decodedInput["axis"] as? String, "vertical")
    XCTAssertEqual((outerFacts[0].decodedInput["anchor"] as? [String: Any])?["canonicalPath"] as? String, "Scrollable#pager")
    XCTAssertEqual(outerFacts[0].decodedInput["axis"] as? String, "horizontal")
    XCTAssertNotEqual(inner[0].decodedInput["scrollableId"] as? String, outerFacts[0].decodedInput["scrollableId"] as? String)
  }

  func testAListWithAndWithoutRowHintsHasTheSameScrollAnchor() throws {
    func anchorPath(hinted: Bool) throws -> String {
      var list: UIScrollView!
      let window = makeWindow { root in
        let made = scrollable(in: root, CGRect(x: 0, y: 0, width: 390, height: 300), content: CGSize(width: 390, height: 4000), id: "feed")
        list = made.scroll
        let container = plain(in: list, CGRect(x: 0, y: 0, width: 390, height: 4000))
        for index in 0..<3 {
          let row = rn(in: container, CGRect(x: 0, y: CGFloat(index) * 100, width: 390, height: 90), id: "row", accessible: true)
          if hinted { TugboatAdapters.setListItemIndex(index, on: row) }
        }
      }
      let clock = ManualClock()
      var facts: [AdapterFact] = []
      let observer = scrollObserver(in: window, clock: clock) { facts.append($0) }
      observer.discover(in: window)
      defer {
        observer.stop()
        hosted?.close()  // the second window must not be a modal over the first
        hosted = nil
      }
      let sent = scrollFacts(of: list, to: CGPoint(x: 0, y: 120), observer: observer, clock: clock) { facts }
      return try XCTUnwrap((sent[0].decodedInput["anchor"] as? [String: Any])?["canonicalPath"] as? String)
    }
    XCTAssertEqual(try anchorPath(hinted: false), "Scrollable#feed")
    XCTAssertEqual(try anchorPath(hinted: true), "Scrollable#feed")
  }

  /// iOS 27 builds the navigation bar's buttons in one SwiftUI hosting view; earlier versions use plain UIKit
  /// bar button views, so the same controls have no `Host#` segment.
  static var barIsOneHostingView: Bool {
    ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
  }

  /// A real `UINavigationController` (iOS 27: one hosting view for the whole bar) with a back button and two
  /// right bar buttons: each button is its own target, the title is none. Before iOS 27 the bar has no hosting
  /// view, so a button's path is `Control#<k>` without a `Host#` parent.
  func testRealNavigationBarButtonsAreDistinctControlTargets() throws {
    let first = UIViewController()
    first.title = "List"
    let second = UIViewController()
    second.title = "Details"
    second.navigationItem.rightBarButtonItems = [
      UIBarButtonItem(title: "Edit", style: .plain, target: nil, action: nil),
      UIBarButtonItem(title: "Share", style: .plain, target: nil, action: nil),
    ]
    let nav = UINavigationController(rootViewController: first)
    nav.pushViewController(second, animated: false)
    TugboatAdapters.setScreen(name: "Details", instanceId: "Details")
    let window = HostedWindow(controller: nav)
    hosted = window
    window.settle(0.6)
    let controls = Self.descendants(of: nav.navigationBar).filter {
      $0 is UIControl && !$0.isHidden && $0.bounds.width > 0 && $0.bounds.height > 0
    }
    let buttons = controls.filter { view in
      !String(describing: type(of: view)).contains("Title") && !controls.contains { $0 !== view && view.isDescendant(of: $0) }
    }
    let title = controls.first { String(describing: type(of: $0)).contains("Title") }
    try XCTSkipIf(buttons.count < 3, "the navigation bar did not build three bar buttons: \(buttons.count)")
    let anchors = try buttons.map { try anchor($0, in: window.window) }
    XCTAssertEqual(Set(anchors.map { $0.fingerprint }).count, buttons.count, "\(anchors.map { $0.canonicalPath })")
    XCTAssertEqual(Set(anchors.map { $0.canonicalPath }).count, buttons.count)
    for anchor in anchors {
      if Self.barIsOneHostingView {
        XCTAssertTrue(anchor.canonicalPath.contains("/Control#"), anchor.canonicalPath)
      } else {
        XCTAssertTrue(anchor.canonicalPath.split(separator: "/").last?.hasPrefix("Control#") == true, anchor.canonicalPath)
      }
      XCTAssertEqual(anchor.role, "button")
      XCTAssertEqual(anchor.actions, ["tap"])
      XCTAssertEqual(anchor.enabled, true)
    }
    if let title = title {
      guard case let .failed(reason) = tap(title, in: window.window) else {
        return XCTFail("the navigation bar title is not a control tap")
      }
      XCTAssertEqual(reason, .noActionableCandidate)
    }
  }

  /// A hosted SwiftUI view under React Native: only a UIKit control is a target. Text, empty space and a
  /// SwiftUI `Button` (no UIControl behind it) resolve to no target, as a dead tap does.
  func testAHostedSwiftUIViewWithTextAndAButtonHasNoControlTarget() throws {
    let content = VStack {
      Text("Hello").frame(width: 200, height: 40)
      Button("Go") {}.frame(width: 200, height: 40)
    }
    let window = HostedWindow(content)
    hosted = window
    TugboatAdapters.setScreen(name: "Home", instanceId: "Home")
    let resolver = AnchorResolver(tags: TagRegistry(), screens: screens)
    for point in [CGPoint(x: 195, y: 422), CGPoint(x: 195, y: 460), CGPoint(x: 20, y: 20), CGPoint(x: 195, y: 800)] {
      guard case let .failed(reason) = resolver.tapEvidence(in: window.window, at: point) else {
        return XCTFail("a hosted SwiftUI tap at \(point) is no control tap")
      }
      XCTAssertEqual(reason, .noActionableCandidate)
    }
  }

  func testAControlInAHostingViewIsAHostControlTarget() throws {
    var first: UIView!
    var second: UIView!
    var text: UIView!
    let window = makeWindow { root in
      let bar = rn(FakeRNSafeArea.self, in: root, CGRect(x: 0, y: 0, width: 390, height: 60))
      let host = plain(in: bar, CGRect(x: 0, y: 0, width: 390, height: 60), as: FakeBarButtonHostingView.self)
      let wrapper = plain(in: host, CGRect(x: 0, y: 0, width: 390, height: 60))
      first = plain(in: wrapper, CGRect(x: 10, y: 10, width: 44, height: 44), as: UIControl.self)
      second = plain(in: wrapper, CGRect(x: 330, y: 10, width: 44, height: 44), as: UIControl.self)
      text = plain(in: host, CGRect(x: 100, y: 10, width: 100, height: 40))
    }
    let one = try anchor(first, in: window)
    let two = try anchor(second, in: window)
    XCTAssertEqual(one.canonicalPath, "Host#0/Control#0")
    XCTAssertEqual(two.canonicalPath, "Host#0/Control#1")
    XCTAssertNotEqual(one.fingerprint, two.fingerprint)
    XCTAssertEqual(one.actions, ["tap"])
    guard case let .failed(reason) = tap(text, in: window) else { return XCTFail("a non-control area is no target") }
    XCTAssertEqual(reason, .noActionableCandidate)
  }

  /// A React Native `Pressable` as a bar item's custom view (`headerRight` of `react-native-screens`) on a real
  /// `UINavigationController`: it resolves by the React Native rules, not by the UIControl rule. Under the
  /// iOS 27 bar's hosting view the path is `Host#<k>/.../Pressable#save`; before iOS 27 there is no host.
  func testAReactNativePressableInARealNavigationBarIsATarget() throws {
    let first = UIViewController()
    let second = UIViewController()
    second.title = "Details"
    let item = FakeRNView(frame: CGRect(x: 0, y: 0, width: 80, height: 36))
    item.isAccessibilityElement = true
    item.accessibilityIdentifier = "save"
    let label = FakeRNParagraph(frame: CGRect(x: 0, y: 0, width: 80, height: 36))
    item.addSubview(label)
    second.navigationItem.rightBarButtonItem = UIBarButtonItem(customView: item)
    let nav = UINavigationController(rootViewController: first)
    nav.pushViewController(second, animated: false)
    TugboatAdapters.setScreen(name: "Details", instanceId: "Details")
    let window = HostedWindow(controller: nav)
    hosted = window
    window.settle(0.6)
    try XCTSkipIf(label.window == nil || label.bounds.width == 0, "the bar did not host the custom view")
    let outcome = tap(label, in: window.window, route: "Details")
    guard case let .anchor(result) = outcome else {
      return XCTFail("expected an anchor for \(outcome)")
    }
    if Self.barIsOneHostingView {
      XCTAssertTrue(result.canonicalPath.hasPrefix("Host#"), result.canonicalPath)
      XCTAssertTrue(result.canonicalPath.hasSuffix("/Pressable#save"), result.canonicalPath)
    } else {
      XCTAssertTrue(result.canonicalPath.split(separator: "/").last == "Pressable#save", result.canonicalPath)
    }
    XCTAssertEqual(result.tag, "save")
    XCTAssertEqual(result.role, "button")
    XCTAssertEqual(result.actions, ["tap"])
  }

  /// The same under a hosting view with the zero-size containers of iOS 27 between the host and the item, and a
  /// native control beside it: the `Pressable` is `Host#0/Pressable#save`, the control is `Host#0/Control#0`.
  func testAReactNativePressableUnderAHostingViewBeatsTheControlRule() throws {
    var pressable: UIView!
    var inner: UIView!
    var control: UIView!
    let window = makeWindow { root in
      let bar = rn(FakeRNSafeArea.self, in: root, CGRect(x: 0, y: 0, width: 390, height: 60))
      let host = plain(in: bar, CGRect(x: 0, y: 0, width: 390, height: 60), as: FakeBarButtonHostingView.self)
      let zero = plain(in: host, CGRect(x: 0, y: 0, width: 0, height: 0), as: FakeZeroSizeContainer.self)
      pressable = rn(in: zero, CGRect(x: 280, y: 10, width: 80, height: 40), id: "save", accessible: true)
      inner = rn(FakeRNParagraph.self, in: pressable, CGRect(x: 0, y: 0, width: 80, height: 40))
      control = plain(in: host, CGRect(x: 10, y: 10, width: 44, height: 44), as: UIControl.self)
    }
    for view in [pressable!, inner!] {
      let result = try anchor(view, in: window)
      XCTAssertEqual(result.canonicalPath, "Host#0/Pressable#save")
      XCTAssertEqual(result.tag, "save")
    }
    XCTAssertEqual(try anchor(control, in: window).canonicalPath, "Host#0/Control#0")
  }

  private static func descendants(of view: UIView) -> [UIView] {
    view.subviews.flatMap { [$0] + descendants(of: $0) }
  }

  // MARK: Masks are transparent to the path

  /// Builds one node of `conformance/fingerprint/react_native_mask/transparent.json`, wrapped in a
  /// `<Tugboat.Sensitive>` view when `wrap` and the node says `sensitive`.
  private func build(
    _ node: [String: Any], in parent: UIView, _ frame: CGRect, wrap: Bool, targets: inout [UIView]
  ) {
    var container = parent
    var nodeFrame = frame
    if wrap, node["sensitive"] as? Bool == true {
      let mask = rn(FakeRNSensitive.self, in: parent, frame, id: node["sensitiveTestID"] as? String)
      container = mask
      nodeFrame = mask.bounds
    }
    let id = node["testID"] as? String
    let view: UIView
    switch node["role"] as? String {
    case "Text": view = rn(FakeRNParagraph.self, in: container, nodeFrame, id: id)
    case "Image": view = rn(FakeRNImage.self, in: container, nodeFrame, id: id)
    case "Scrollable": view = rn(FakeRNScroll.self, in: container, nodeFrame, id: id)
    case "TextInput": view = rn(FakeRNTextInput.self, in: container, nodeFrame, id: id)
    case "Pressable": view = rn(FakeRNView.self, in: container, nodeFrame, id: id, accessible: true)
    default: view = rn(FakeRNView.self, in: container, nodeFrame, id: id)
    }
    if node["target"] as? Bool == true { targets.append(view) }
    let children = node["children"] as? [[String: Any]] ?? []
    let height = nodeFrame.height / CGFloat(max(children.count, 1))
    for (index, child) in children.enumerated() {
      build(
        child, in: view, CGRect(x: 0, y: CGFloat(index) * height, width: nodeFrame.width, height: height),
        wrap: wrap, targets: &targets)
    }
  }

  func testASensitiveWrapperIsNeitherASegmentNorAnExcludedSubtreeAndNeverChangesTheFingerprint() throws {
    // The fixture is shared with Android (`ReactNativeIdentityTest`).
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("conformance/fingerprint/react_native_mask/transparent.json")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let cases = try XCTUnwrap(object["cases"] as? [[String: Any]])
    XCTAssertGreaterThanOrEqual(cases.count, 4)
    for entry in cases {
      let name = try XCTUnwrap(entry["name"] as? String)
      let tree = try XCTUnwrap(entry["tree"] as? [String: Any])
      var anchors: [TargetAnchor] = []
      for wrap in [false, true] {
        var targets: [UIView] = []
        let window = makeWindow { root in
          build(tree, in: root, CGRect(x: 0, y: 0, width: 390, height: 600), wrap: wrap, targets: &targets)
        }
        XCTAssertEqual(targets.count, 1, "\(name): one target")
        let anchor = try scrollAnchor(try XCTUnwrap(targets.first), in: window)
        XCTAssertEqual(anchor.canonicalPath, entry["canonicalPath"] as? String, "\(name) (wrapped=\(wrap))")
        anchors.append(anchor)
        hosted?.close()
        hosted = nil
      }
      XCTAssertEqual(anchors[0].fingerprint, anchors[1].fingerprint, "\(name): the wrapper changed the fingerprint")
    }
  }

  func testNoRoleTokenEverNamesAReactClass() throws {
    var node: UIView!
    let window = makeWindow { root in
      let area = rn(FakeRNSafeArea.self, in: root, CGRect(x: 0, y: 0, width: 390, height: 300), id: "area")
      node = rn(FakeRNSafeArea.self, in: area, CGRect(x: 0, y: 0, width: 100, height: 100), accessible: true)
    }
    XCTAssertEqual(try anchor(node, in: window).canonicalPath, "Node#area/Pressable#0", "an accessible node is a Pressable")
    XCTAssertFalse(try anchor(node, in: window).canonicalPath.contains("RCT"))
  }

  func testHiddenAndZeroSizeViewsAreExcludedWithTheirSubtrees() throws {
    var visible: UIView!
    let window = makeWindow { root in
      let hidden = rn(in: root, CGRect(x: 0, y: 0, width: 100, height: 40), accessible: true)
      hidden.isHidden = true
      let zero = rn(in: root, CGRect(x: 0, y: 50, width: 0, height: 0), accessible: true)
      _ = rn(in: zero, CGRect(x: 0, y: 0, width: 50, height: 50), accessible: true)
      visible = rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50), accessible: true)
    }
    XCTAssertEqual(try anchor(visible, in: window).canonicalPath, "Pressable#0")
  }

  func testRouteKeyIsJavaScriptsOrRnRootAndNeverAControllersName() throws {
    var button: UIView!
    let window = makeWindow { root in
      button = rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50), accessible: true)
    }
    let named = try anchor(button, in: window, route: "Tabs/Home")
    XCTAssertEqual(named.routeKey, "Tabs/Home")
    screens.reset()
    let unnamed = try anchor(button, in: window, route: nil)
    XCTAssertEqual(unnamed.routeKey, "rn:root")
    XCTAssertEqual(unnamed.confidence, .low)
    XCTAssertEqual(unnamed.canonicalPath, named.canonicalPath)
  }

  func testIdentityIsOffUntilTheAdapterTurnsItOn() {
    TugboatAdapters.setReactNativeIdentity(testIdInPath: nil)
    var button: UIView!
    let window = makeWindow { root in
      button = rn(in: root, CGRect(x: 20, y: 100, width: 200, height: 50), accessible: true)
    }
    if case .anchor = tap(button, in: window) { XCTFail("without the adapter a plain view is no target") }
  }

  // MARK: testID floor

  func testTheSharedFixtureOfAcceptedAndRejectedTestIDs() throws {
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("conformance/fingerprint/react_native_testid/usable.json")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let usable = try XCTUnwrap(object["usable"] as? [String])
    let notUsable = try XCTUnwrap(object["notUsable"] as? [[String: String]])
    XCTAssertFalse(usable.isEmpty)
    XCTAssertFalse(notUsable.isEmpty)
    for value in usable {
      XCTAssertEqual(ReactNativeTestID.usable(value), value, "usable: \(value)")
    }
    for entry in notUsable {
      let value = try XCTUnwrap(entry["value"])
      XCTAssertNil(ReactNativeTestID.usable(value), "\(entry["rule"] ?? ""): \(value)")
    }
  }

  func testSegmentNamesEscapePercentHashAndSlash() {
    XCTAssertEqual(ReactNativeTestID.escaped("a/b#c%d"), "a%2Fb%23c%25d")
  }
}
#endif
