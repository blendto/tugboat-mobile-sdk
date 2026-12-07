import UIKit
import XCTest

/// BLE-644: the mask rules React Native adds to the screenshot walk (`ReactNativeMasks.swift`, compiled
/// into this bundle on its own): the root view, the ladder, views it cannot classify. React Native's
/// classes are not importable here, so the rules are tested through `ReactNativeViewTypes` with fake
/// classes; the class checks behind it run on a simulator (`tools/maskcheck_ios.py`). Mirrors
/// `ReactNativeMasksTest.kt`.
final class ReactNativeMasksTests: XCTestCase {
  private final class Root: UIView {}
  private final class Text: UIView {}
  private final class Image: UIView {}
  private final class Plain: UIView {}
  private final class Svg: UIView {}
  private final class Spinner: UIView {}

  private var managed = true

  private struct Types: ReactNativeViewTypes {
    let managed: () -> Bool
    func isRoot(_ view: UIView) -> Bool { view is Root }
    func isText(_ view: UIView) -> Bool { view is Text }
    func isMedia(_ view: UIView) -> Bool { view is Image }
    func isPlain(_ view: UIView) -> Bool { view is Plain }
    func isManaged(_ view: UIView) -> Bool { managed() }
    func isKnownHarmless(_ view: UIView) -> Bool { view is Spinner }
  }

  private var masks = ReactNativeMasks()
  private lazy var types = Types(managed: { [unowned self] in self.managed })

  override func setUp() {
    super.setUp()
    masks = ReactNativeMasks()
    masks.setVersion(["major": 0, "minor": 88])
  }

  private func classify(_ view: UIView) -> ReactNativeMaskAnswer? {
    masks.classify(view, types: types)
  }

  func testTextAndImageClassesAreTextAndMediaByType() {
    XCTAssertEqual(classify(Text()), .text)
    XCTAssertEqual(classify(Image()), .media)
  }

  func testASubviewlessViewOfAClassItDoesNotKnowIsMediaWhenReactNativeManagesIt() {
    XCTAssertEqual(classify(Svg()), .media)
    managed = false
    XCTAssertNil(classify(Svg()), "not a React Native view")
  }

  func testPlainViewsSpinnersAndContainersWithSubviewsAreNotBoxed() {
    XCTAssertNil(classify(Plain()))
    XCTAssertNil(classify(Spinner()))
    let container = Svg()
    container.addSubview(UILabel())
    XCTAssertNil(classify(container), "a container is walked, its subviews classified")
  }

  func testTheRootViewIsMaskedWholeOnAnUnverifiedVersionOnly() {
    XCTAssertNil(classify(Root()))
    masks.setVersion(["major": 0, "minor": 89])
    XCTAssertEqual(classify(Root()), .wholeView)
    masks.setVersion(["major": 0, "minor": 88])
    XCTAssertNil(classify(Root()))
    masks.setVersion(nil)
    XCTAssertEqual(classify(Root()), .wholeView, "an unknown version fails closed")
  }

  func testVerifiedVersionsAreMinors81And88Only() {
    XCTAssertTrue(ReactNativeMasks.isVerified(["major": 0, "minor": 88, "patch": 1]))
    XCTAssertTrue(ReactNativeMasks.isVerified(["major": 0, "minor": 81, "patch": 6]))
    XCTAssertFalse(ReactNativeMasks.isVerified(["major": 0, "minor": 87]))
    XCTAssertFalse(ReactNativeMasks.isVerified(["major": 0, "minor": 82]))
    XCTAssertFalse(ReactNativeMasks.isVerified(["major": 1, "minor": 81]))
    XCTAssertFalse(ReactNativeMasks.isVerified(["major": 1, "minor": 88]))
    XCTAssertFalse(ReactNativeMasks.isVerified([:]))
    XCTAssertFalse(ReactNativeMasks.isVerified(nil))
  }

  func testAMarkIsMissingWhenExpectedAndNoViewWasEverCreatedForIt() {
    XCTAssertFalse(masks.missingMark)
    masks.expect("a")
    XCTAssertTrue(masks.missingMark)
    let view = UIView()
    masks.created("a", view: view)
    XCTAssertFalse(masks.missingMark)
    masks.release("a")
    XCTAssertFalse(masks.missingMark)
  }

  func testACreatedViewStaysCreatedWhenJavaScriptReleasesAndExpectsAgain() {
    let view = UIView()
    masks.expect("a")
    masks.created("a", view: view)
    masks.release("a")
    masks.expect("a")
    XCTAssertFalse(masks.missingMark, "a frozen or hidden screen re-expects a view that still exists")
  }

  func testDroppedForgetsTheViewAndTheExpectation() {
    masks.expect("a")
    masks.created("a", view: UIView())
    masks.dropped("a")
    XCTAssertFalse(masks.missingMark)
    masks.expect("a")
    XCTAssertTrue(masks.missingMark, "the view is gone: expecting it again is a missing mark")
  }

  func testResetForgetsEverythingTheOldContextExpected() {
    masks.expect("a")
    masks.expect("b")
    masks.created("b", view: UIView())
    masks.reset()
    XCTAssertFalse(masks.missingMark)
    masks.expect("b")
    XCTAssertTrue(masks.missingMark)
  }

  func testAMissingMarkMasksTheRootViewWhole() {
    masks.expect("a")
    XCTAssertEqual(classify(Root()), .wholeView)
    masks.created("a", view: UIView())
    XCTAssertNil(classify(Root()))
  }

  func testTheWindowIsMaskedWholeWhenAMarkIsMissingAndNoRootViewIsBelowIt() {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    window.addSubview(UIView())
    XCTAssertNil(classify(window), "no mark missing")
    masks.expect("a")
    XCTAssertEqual(classify(window), .wholeFrame)
    let nested = UIView()
    nested.addSubview(Root())
    window.addSubview(nested)
    XCTAssertNil(classify(window), "a root view below the window masks itself whole instead")
  }

  func testAViewThatIsNotTheWindowIsNeverAskedForTheWholeFrame() {
    masks.expect("a")
    managed = false
    XCTAssertNil(classify(Plain()))
  }

  // React Native content presented outside the root view (a `<Modal>`, a modally presented native-stack
  // screen): the walk reaches its views without passing the root, so a managed view it reaches is one.

  func testAReactViewReachedOutsideTheRootIsBoxedWholeWhileAMarkIsMissing() {
    XCTAssertNil(classify(Plain()), "verified, no mark missing: the normal rules")
    masks.expect("a")
    XCTAssertEqual(classify(Plain()), .wholeView, "a presented container")
    XCTAssertEqual(classify(Text()), .wholeView, "text in a presented screen is covered by the box")
    managed = false
    XCTAssertNil(classify(Plain()), "a view React Native does not manage is not a presented React view")
    managed = true
    masks.created("a", view: UIView())
    XCTAssertNil(classify(Plain()), "the mark was placed: the normal rules again")
  }

  func testAReactViewReachedOutsideTheRootIsBoxedWholeOnAnUnverifiedVersion() {
    masks.setVersion(["major": 0, "minor": 89])
    XCTAssertEqual(classify(Plain()), .wholeView)
    XCTAssertEqual(classify(Image()), .wholeView)
    masks.setVersion(nil)
    XCTAssertEqual(classify(Plain()), .wholeView, "an unknown version fails closed")
  }

  // The one-time warning

  func testAnUnverifiedVersionWarnsOnceNamingTheVersionAndTheEffect() {
    var messages: [String] = []
    masks.onUnverifiedVersion = { messages.append($0) }
    masks.setVersion(["major": 0, "minor": 88, "patch": 1])
    XCTAssertTrue(messages.isEmpty, "a verified version says nothing")
    masks.setVersion(["major": 0, "minor": 89, "patch": 0])
    masks.setVersion(["major": 0, "minor": 90])
    XCTAssertEqual(messages.count, 1, "one warning per process")
    XCTAssertTrue(messages[0].contains("React Native 0.89 is not verified for Tugboat masks"), messages[0])
    XCTAssertTrue(messages[0].contains("the app view is masked whole"), messages[0])
  }

  func testAnUnknownVersionWarnsToo() {
    var messages: [String] = []
    masks.onUnverifiedVersion = { messages.append($0) }
    masks.setVersion(nil)
    XCTAssertEqual(messages.count, 1)
    XCTAssertTrue(messages[0].contains("React Native unknown"), messages[0])
  }
}
