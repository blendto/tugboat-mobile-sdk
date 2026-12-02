#if canImport(UIKit)
import UIKit
import WebKit
import XCTest

@_spi(TugboatAdapters) @testable import Tugboat

/// `TugboatConfig.MaskLevel` (BLE-781): `allText` masks text and editable fields and not images;
/// `sensitiveInputsOnly` masks secure inputs only. What the SDK cannot see into, sensitive marks and
/// the host's whole-view and whole-frame answers stay masked at every level.
final class MaskLevelTests: XCTestCase {
  private var hosted: HostedWindow?

  override func tearDown() {
    TugboatAdapters.setMaskClassifier(nil)
    hosted?.close()
    hosted = nil
    super.tearDown()
  }

  private struct Screen {
    let window: UIWindow
    let views: [String: UIView]
  }

  private func makeScreen(_ build: (UIView, (String, UIView, CGRect) -> Void) -> Void) -> Screen {
    var views: [String: UIView] = [:]
    let controller = UIViewController()
    controller.view.backgroundColor = .white
    build(controller.view) { name, view, frame in
      view.frame = frame
      controller.view.addSubview(view)
      views[name] = view
    }
    let window = HostedWindow(controller: controller)
    hosted = window
    return Screen(window: window.window, views: views)
  }

  private func standardScreen() -> Screen {
    makeScreen { _, add in
      let label = UILabel()
      label.text = "Account balance"
      add("label", label, CGRect(x: 20, y: 60, width: 200, height: 30))
      let image = UIImageView(image: UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { c in
        UIColor.systemPink.setFill()
        c.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
      })
      add("image", image, CGRect(x: 20, y: 110, width: 60, height: 60))
      add("plain", UITextField(), CGRect(x: 20, y: 190, width: 200, height: 30))
      let secure = UITextField()
      secure.isSecureTextEntry = true
      add("secure", secure, CGRect(x: 20, y: 240, width: 200, height: 30))
      let email = UITextField()
      email.keyboardType = .emailAddress
      add("emailKeyboard", email, CGRect(x: 20, y: 290, width: 200, height: 30))
      let phone = UITextField()
      phone.textContentType = .telephoneNumber
      add("phoneContent", phone, CGRect(x: 20, y: 340, width: 200, height: 30))
      let secureView = UITextView()
      secureView.isSecureTextEntry = true
      add("secureTextView", secureView, CGRect(x: 20, y: 390, width: 200, height: 30))
      add("plainTextView", UITextView(), CGRect(x: 20, y: 440, width: 200, height: 30))
      let web = WKWebView()
      add("web", web, CGRect(x: 20, y: 490, width: 200, height: 60))
      let marked = UIView()
      marked.backgroundColor = .magenta
      TugboatAdapters.markSensitive(marked)
      add("marked", marked, CGRect(x: 20, y: 570, width: 200, height: 40))
    }
  }

  private func masked(_ screen: Screen, _ name: String, level: TugboatConfig.MaskLevel) -> Bool {
    let masks = WindowMasks.compute(screen.window, level: level)
    guard masks.fallback == nil else { return true }
    return masks.fractionMasked(of: hosted!.frame(of: screen.views[name]!), in: screen.window) >= 0.99
  }

  func testAllTextAndMediaMasksTextImagesAndEveryField() {
    let screen = standardScreen()
    for name in screen.views.keys {
      XCTAssertTrue(masked(screen, name, level: .allTextAndMedia), name)
    }
  }

  func testAllTextMasksTextAndEditableFieldsNotImages() {
    let screen = standardScreen()
    for name in ["label", "plain", "secure", "emailKeyboard", "phoneContent", "secureTextView", "plainTextView"] {
      XCTAssertTrue(masked(screen, name, level: .allText), name)
    }
    XCTAssertFalse(masked(screen, "image", level: .allText))
  }

  func testSensitiveInputsOnlyMasksSecureInputsOnly() {
    let screen = standardScreen()
    for name in ["secure", "emailKeyboard", "phoneContent", "secureTextView"] {
      XCTAssertTrue(masked(screen, name, level: .sensitiveInputsOnly), name)
    }
    for name in ["label", "image", "plain", "plainTextView"] {
      XCTAssertFalse(masked(screen, name, level: .sensitiveInputsOnly), name)
    }
  }

  func testSensitiveInputsOnlyReadsKeyboardAndContentTypeOnMultilineFieldsToo() {
    let screen = makeScreen { _, add in
      let email = UITextView()
      email.keyboardType = .emailAddress
      add("emailView", email, CGRect(x: 20, y: 60, width: 200, height: 30))
      let phone = UITextView()
      phone.textContentType = .telephoneNumber
      add("phoneView", phone, CGRect(x: 20, y: 110, width: 200, height: 30))
      let password = UITextField()
      password.textContentType = .password
      add("passwordField", password, CGRect(x: 20, y: 160, width: 200, height: 30))
      let fresh = UITextView()
      fresh.textContentType = .newPassword
      add("newPasswordView", fresh, CGRect(x: 20, y: 210, width: 200, height: 30))
      let number = UITextField()
      number.keyboardType = .numberPad
      add("numberPad", number, CGRect(x: 20, y: 260, width: 200, height: 30))
    }
    for name in ["emailView", "phoneView", "passwordField", "newPasswordView"] {
      XCTAssertTrue(masked(screen, name, level: .sensitiveInputsOnly), name)
    }
    XCTAssertFalse(masked(screen, "numberPad", level: .sensitiveInputsOnly))
  }

  func testOpaqueContentAndSensitiveMarksStayMaskedAtEveryLevel() {
    let screen = standardScreen()
    for level in [TugboatConfig.MaskLevel.allTextAndMedia, .allText, .sensitiveInputsOnly] {
      XCTAssertTrue(masked(screen, "web", level: level), "web view at \(level)")
      XCTAssertTrue(masked(screen, "marked", level: level), "sensitive mark at \(level)")
    }
  }

  func testHostAnswersAtEachLevel() {
    var text: UIView?
    var media: UIView?
    var whole: UIView?
    let screen = makeScreen { _, add in
      let a = UIView(), b = UIView(), c = UIView()
      for v in [a, b, c] { v.backgroundColor = .lightGray }
      add("text", a, CGRect(x: 20, y: 100, width: 100, height: 40))
      add("media", b, CGRect(x: 20, y: 200, width: 100, height: 40))
      add("whole", c, CGRect(x: 20, y: 300, width: 100, height: 40))
      text = a
      media = b
      whole = c
    }
    TugboatAdapters.setMaskClassifier { view in
      if view === text { return .text }
      if view === media { return .media }
      if view === whole { return .wholeView }
      return nil
    }
    XCTAssertTrue(masked(screen, "text", level: .allTextAndMedia))
    XCTAssertTrue(masked(screen, "media", level: .allTextAndMedia))
    XCTAssertTrue(masked(screen, "text", level: .allText))
    XCTAssertFalse(masked(screen, "media", level: .allText))
    XCTAssertFalse(masked(screen, "text", level: .sensitiveInputsOnly))
    XCTAssertFalse(masked(screen, "media", level: .sensitiveInputsOnly))
    for level in [TugboatConfig.MaskLevel.allTextAndMedia, .allText, .sensitiveInputsOnly] {
      XCTAssertTrue(masked(screen, "whole", level: level), "whole view at \(level)")
    }
  }

  func testHostTextAnswerStillMasksASecureFieldBelowIt() {
    var wrapper: UIView?
    let screen = makeScreen { _, add in
      let w = UIView()
      let field = UITextField()
      field.isSecureTextEntry = true
      field.frame = CGRect(x: 0, y: 0, width: 200, height: 30)
      w.addSubview(field)
      add("wrapper", w, CGRect(x: 20, y: 100, width: 200, height: 30))
      wrapper = w
    }
    TugboatAdapters.setMaskClassifier { $0 === wrapper ? .text : nil }
    XCTAssertTrue(masked(screen, "wrapper", level: .sensitiveInputsOnly))
  }

  func testHostWholeFrameAnswerMasksTheFrameAtEveryLevel() {
    let screen = makeScreen { _, _ in }
    TugboatAdapters.setMaskClassifier { $0 is UIWindow ? .wholeFrame : nil }
    for level in [TugboatConfig.MaskLevel.allTextAndMedia, .allText, .sensitiveInputsOnly] {
      XCTAssertNotNil(WindowMasks.compute(screen.window, level: level).fallback, "\(level)")
    }
  }
}
#endif
