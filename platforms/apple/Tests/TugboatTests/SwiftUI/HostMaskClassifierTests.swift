#if canImport(UIKit)
import UIKit
import XCTest

@_spi(TugboatAdapters) @testable import Tugboat

/// `TugboatAdapters.setMaskClassifier`: a framework adapter's answer for a view
/// it owns. An answer only adds coverage.
final class HostMaskClassifierTests: XCTestCase {
  private var hosted: HostedWindow?

  override func tearDown() {
    TugboatAdapters.setMaskClassifier(nil)
    hosted?.close()
    hosted = nil
    super.tearDown()
  }

  private func makeWindow(_ build: (UIView) -> Void) -> UIWindow {
    let controller = UIViewController()
    controller.view.backgroundColor = .white
    build(controller.view)
    let window = HostedWindow(controller: controller)
    hosted = window
    return window.window
  }

  @discardableResult
  private func box(_ parent: UIView, _ frame: CGRect, as type: UIView.Type = UIView.self) -> UIView {
    let view = type.init(frame: frame)
    view.backgroundColor = .lightGray
    parent.addSubview(view)
    return view
  }

  private func fraction(_ masks: MaskResult, _ view: UIView, _ window: UIWindow) -> Double {
    masks.fractionMasked(of: hosted!.frame(of: view), in: window)
  }

  func testTextAndMediaAnswersMaskAPlainViewAndCountIt() {
    var text: UIView?
    var media: UIView?
    var plain: UIView?
    let window = makeWindow { root in
      text = box(root, CGRect(x: 20, y: 100, width: 100, height: 40))
      media = box(root, CGRect(x: 20, y: 200, width: 100, height: 40))
      plain = box(root, CGRect(x: 20, y: 300, width: 100, height: 40))
    }
    TugboatAdapters.setMaskClassifier { view in
      if view === text { return .text }
      if view === media { return .media }
      return nil
    }
    let masks = WindowMasks.compute(window)
    XCTAssertNil(masks.fallback)
    XCTAssertEqual(fraction(masks, text!, window), 1.0)
    XCTAssertEqual(fraction(masks, media!, window), 1.0)
    XCTAssertEqual(fraction(masks, plain!, window), 0.0)
    XCTAssertEqual(masks.stats.uiKitText, 1)
    XCTAssertEqual(masks.stats.uiKitImages, 1)
  }

  func testWholeViewMasksTheViewAndDoesNotWalkItsChildren() {
    var whole: UIView?
    var child: UIView?
    var asked: [UIView] = []
    let window = makeWindow { root in
      whole = box(root, CGRect(x: 20, y: 100, width: 200, height: 120))
      child = box(whole!, CGRect(x: 10, y: 10, width: 50, height: 20))
    }
    TugboatAdapters.setMaskClassifier { view in
      asked.append(view)
      return view === whole ? .wholeView : nil
    }
    let masks = WindowMasks.compute(window)
    XCTAssertNil(masks.fallback)
    XCTAssertEqual(fraction(masks, whole!, window), 1.0)
    XCTAssertEqual(fraction(masks, child!, window), 1.0)
    XCTAssertEqual(masks.stats.failClosedViews, 1)
    XCTAssertFalse(asked.contains { $0 === child }, "nothing below a whole-view answer is walked")
  }

  func testWholeViewAlsoMasksChildrenDrawnOutsideItsBounds() {
    var zero: UIView?
    var below: UIView?
    var small: UIView?
    var overflow: UIView?
    let window = makeWindow { root in
      zero = box(root, CGRect(x: 20, y: 100, width: 200, height: 0))
      below = box(zero!, CGRect(x: 0, y: 40, width: 100, height: 30))
      small = box(root, CGRect(x: 20, y: 300, width: 200, height: 20))
      overflow = box(small!, CGRect(x: 0, y: 60, width: 100, height: 30))
    }
    // Normal state: the children answer `.text`. Fail-closed: the containers answer `.wholeView`.
    TugboatAdapters.setMaskClassifier { view in (view === below || view === overflow) ? .text : nil }
    var masks = WindowMasks.compute(window)
    XCTAssertEqual(fraction(masks, below!, window), 1.0)
    XCTAssertEqual(fraction(masks, overflow!, window), 1.0)
    TugboatAdapters.setMaskClassifier { view in (view === zero || view === small) ? .wholeView : nil }
    masks = WindowMasks.compute(window)
    XCTAssertEqual(fraction(masks, below!, window), 1.0, "a zero-height whole view still masks its overflowing child")
    XCTAssertEqual(fraction(masks, overflow!, window), 1.0)
  }

  func testWholeViewIsReportedAsWalkExhaustedAndWholeFrameWhenItCoversTheFrame() {
    var whole: UIView?
    var small: UIView?
    let window = makeWindow { root in
      small = box(root, CGRect(x: 20, y: 100, width: 50, height: 50))
      whole = box(root, CGRect(x: 0, y: 0, width: 4000, height: 4000))
    }
    TugboatAdapters.setMaskClassifier { $0 === small ? .wholeView : nil }
    var masks = WindowMasks.compute(window)
    XCTAssertEqual(masks.coverage.reasons, [.walkExhausted], "the engine's reason, not `representable`")
    XCTAssertEqual(masks.coverage.mode, .precise, "a small box is a precise frame")
    TugboatAdapters.setMaskClassifier { $0 === whole ? .wholeView : nil }
    masks = WindowMasks.compute(window)
    XCTAssertEqual(masks.coverage.reasons, [.walkExhausted])
    XCTAssertEqual(masks.coverage.mode, .wholeFrame, "a box over the whole window is a whole frame")
  }

  func testWholeFrameMasksTheWholeFrameAsWalkExhausted() {
    var trigger: UIView?
    let window = makeWindow { root in
      trigger = box(root, CGRect(x: 20, y: 100, width: 10, height: 10))
    }
    TugboatAdapters.setMaskClassifier { $0 === trigger ? .wholeFrame : nil }
    let masks = WindowMasks.compute(window)
    XCTAssertEqual(masks.fallback, .walkLimitExceeded)
    XCTAssertEqual(masks.rects, [.fullFrame])
    XCTAssertEqual(masks.coverage.reasons, [.walkExhausted])
    XCTAssertEqual(masks.coverage.mode, .wholeFrame)
  }

  func testWithoutAClassifierNothingChanges() {
    var plain: UIView?
    let window = makeWindow { root in
      plain = box(root, CGRect(x: 20, y: 100, width: 100, height: 40))
    }
    let before = WindowMasks.compute(window)
    TugboatAdapters.setMaskClassifier { _ in nil }
    let after = WindowMasks.compute(window)
    XCTAssertEqual(before, after)
    XCTAssertEqual(fraction(after, plain!, window), 0.0)
  }

  func testAnAnswerNeverRemovesAMaskUIKitAdds() {
    var label: UIView?
    var other: UIView?
    let window = makeWindow { root in
      label = box(root, CGRect(x: 20, y: 100, width: 100, height: 40), as: UILabel.self)
      other = box(root, CGRect(x: 20, y: 300, width: 100, height: 40))
    }
    XCTAssertEqual(fraction(WindowMasks.compute(window), label!, window), 1.0)
    // The classifier answers for another view, and says nothing about the label.
    TugboatAdapters.setMaskClassifier { $0 === other ? .media : nil }
    let masks = WindowMasks.compute(window)
    XCTAssertEqual(fraction(masks, label!, window), 1.0)
    XCTAssertEqual(fraction(masks, other!, window), 1.0)
  }

  func testHiddenViewsAreNotAsked() {
    var hidden: UIView?
    var child: UIView?
    var asked: [UIView] = []
    let window = makeWindow { root in
      hidden = box(root, CGRect(x: 20, y: 100, width: 100, height: 40))
      child = box(hidden!, CGRect(x: 0, y: 0, width: 10, height: 10))
      hidden!.isHidden = true
    }
    TugboatAdapters.setMaskClassifier { view in
      asked.append(view)
      return .wholeFrame
    }
    let masks = WindowMasks.compute(window)
    XCTAssertFalse(asked.contains { $0 === hidden || $0 === child })
    XCTAssertEqual(masks.fallback, .walkLimitExceeded, "the visible views are still asked")
  }
}
#endif
