import Foundation
import UIKit

/// What the mask walk is told about React Native, and the marks `<Tugboat.Sensitive>`
/// expects (the iOS half of `ReactNativeMasks.kt`). Native reads every rectangle at capture
/// time; JavaScript only says that a mark exists (`expect`, `release`), never where it is.
///
/// The ladder when a mark cannot be placed: the view, then the React root view and any React Native
/// view presented outside it (a `<Modal>`), then the whole frame. A mark is missing when JavaScript
/// expects an id and no native view was ever created for it (`created`). A view created and since detached draws nothing and is not missing.
///
/// This file imports nothing from the Swift host, so the example's unit tests compile it on its own;
/// `TugboatRN` maps `ReactNativeMaskAnswer` to `TugboatHostMask`.
enum ReactNativeMaskAnswer: Equatable {
  case text
  case media
  case wholeView
  case wholeFrame
}

/// The questions the rules ask of a view. Tests answer them without React Native.
protocol ReactNativeViewTypes {
  /// The React root view (`RCTSurfaceHostingView`, `RCTRootView`, or a subclass).
  func isRoot(_ view: UIView) -> Bool
  /// A view that draws text itself (paragraph, text input).
  func isText(_ view: UIView) -> Bool
  /// A view that draws an image itself.
  func isMedia(_ view: UIView) -> Bool
  /// A plain React Native view (exactly `RCTViewComponentView`), a view that draws nothing of its own.
  func isPlain(_ view: UIView) -> Bool
  /// A React Native component view of any kind (a subclass of `RCTViewComponentView`).
  func isManaged(_ view: UIView) -> Bool
  /// A view known to draw nothing that needs masking (an activity indicator, `<Tugboat.Sensitive>`).
  func isKnownHarmless(_ view: UIView) -> Bool
}

/// React Native's own classes, by type and never by class-name patterns.
struct ReactViewTypes: ReactNativeViewTypes {
  private static func classes(_ names: [String]) -> [AnyClass] { names.compactMap { NSClassFromString($0) } }

  private static let roots = classes(["RCTSurfaceHostingView", "RCTRootView"])
  private static let texts = classes(["RCTParagraphComponentView", "RCTTextInputComponentView"])
  private static let images = classes(["RCTImageComponentView"])
  private static let component: AnyClass? = NSClassFromString("RCTViewComponentView")
  private static let harmless = classes(["RCTActivityIndicatorViewComponentView", "TugboatSensitiveViewComponentView"])

  private static func isKind(_ view: UIView, of classes: [AnyClass]) -> Bool {
    classes.contains { view.isKind(of: $0) }
  }

  func isRoot(_ view: UIView) -> Bool { Self.isKind(view, of: Self.roots) }
  func isText(_ view: UIView) -> Bool { Self.isKind(view, of: Self.texts) }
  func isMedia(_ view: UIView) -> Bool { Self.isKind(view, of: Self.images) }
  func isPlain(_ view: UIView) -> Bool { Self.component.map { type(of: view) == $0 } ?? false }
  func isManaged(_ view: UIView) -> Bool { Self.component.map { view.isKind(of: $0) } ?? false }
  func isKnownHarmless(_ view: UIView) -> Bool { Self.isKind(view, of: Self.harmless) }
}

final class ReactNativeMasks {
  static let shared = ReactNativeMasks()

  /// The React Native minors this SDK is tested on. Any other version masks the React root view whole.
  static let verifiedMinors: Set<Int> = [81, 88]

  private struct Weak { weak var view: UIView? }

  private let lock = NSLock()
  private var expected = Set<String>()
  private var created: [String: Weak] = [:]
  // Unknown until the module tells us (before `start`): then the root view is masked whole, fail closed.
  private var versionVerified = false

  /// `version` is what `RCTGetReactNativeVersion()` returns: `major` and `minor` are numbers.
  static func isVerified(_ version: [AnyHashable: Any]?) -> Bool {
    guard let major = (version?["major"] as? NSNumber)?.intValue,
      let minor = (version?["minor"] as? NSNumber)?.intValue
    else { return false }
    return major == 0 && verifiedMinors.contains(minor)
  }

  /// "0.88": the version as the warning names it ("unknown" when React Native did not say).
  static func describe(_ version: [AnyHashable: Any]?) -> String {
    guard let major = (version?["major"] as? NSNumber)?.intValue,
      let minor = (version?["minor"] as? NSNumber)?.intValue
    else { return "unknown" }
    return "\(major).\(minor)"
  }

  /// Called once per process with the warning text when the version is not verified (tests replace it).
  var onUnverifiedVersion: (String) -> Void = { message in NSLog("TugboatRN: %@", message) }
  private var warned = false

  func setVersion(_ version: [AnyHashable: Any]?) {
    let verified = ReactNativeMasks.isVerified(version)
    lock.lock()
    versionVerified = verified
    let warn = !verified && !warned
    if warn { warned = true }
    lock.unlock()
    if warn {
      onUnverifiedVersion(
        "React Native \(ReactNativeMasks.describe(version)) is not verified for Tugboat masks; the app view is masked whole")
    }
  }

  /// JavaScript rendered a `<Tugboat.Sensitive>` with `id`. Any thread.
  func expect(_ id: String) {
    lock.lock()
    expected.insert(id)
    lock.unlock()
  }

  /// JavaScript no longer renders `id`. The native view, if any, is forgotten when it is dropped.
  func release(_ id: String) {
    lock.lock()
    expected.remove(id)
    lock.unlock()
  }

  /// A native view now carries `id` (its prop was applied).
  func created(_ id: String, view: UIView) {
    lock.lock()
    created[id] = Weak(view: view)
    lock.unlock()
  }

  /// The native view for `id` was dropped (recycled or deallocated).
  func dropped(_ id: String) {
    lock.lock()
    created.removeValue(forKey: id)
    expected.remove(id)
    lock.unlock()
  }

  /// A new JavaScript context: nothing from the old one is expected any more.
  func reset() {
    lock.lock()
    expected.removeAll()
    created.removeAll()
    lock.unlock()
  }

  /// True when JavaScript expects a mark no native view was ever created for.
  var missingMark: Bool {
    lock.lock()
    defer { lock.unlock() }
    return expected.contains { created[$0] == nil }
  }

  var isVersionVerified: Bool {
    lock.lock()
    defer { lock.unlock() }
    return versionVerified
  }

  /// The classifier for `TugboatAdapters.setMaskClassifier`. Main thread; nothing here throws.
  func classify(_ view: UIView, types: ReactNativeViewTypes = ReactViewTypes()) -> ReactNativeMaskAnswer? {
    let unsafe = !isVersionVerified || missingMark
    if types.isRoot(view) {
      return unsafe ? .wholeView : nil
    }
    // React Native content presented outside the root view (a `<Modal>`, a modally presented native-stack
    // screen) is in the same window but not under the root, and the walk stops below the root: so any
    // React Native view the walk reaches is outside it. Boxed whole while the rules cannot be trusted.
    if view is UIWindow, missingMark, findRoot(in: view, types: types) == nil { return .wholeFrame }
    if unsafe, !(view is UIWindow), types.isManaged(view) { return .wholeView }
    if types.isText(view) { return .text }
    if types.isMedia(view) { return .media }
    return isUnknownLeaf(view, types: types) ? .media : nil
  }

  /// A view with no subviews that draws something we cannot classify (a vector graphic, a map, a
  /// camera preview): masked at its bounds, like an image. A plain React Native view, an activity
  /// indicator and every container with subviews are not: containers are walked, and their
  /// subviews classified.
  private func isUnknownLeaf(_ view: UIView, types: ReactNativeViewTypes) -> Bool {
    guard types.isManaged(view), view.subviews.isEmpty else { return false }
    return !types.isPlain(view) && !types.isKnownHarmless(view)
  }

  /// The first React root view at or below `view`, or nil. Only walked when a mark is missing.
  private func findRoot(in view: UIView, types: ReactNativeViewTypes) -> UIView? {
    if types.isRoot(view) { return view }
    for child in view.subviews {
      if let root = findRoot(in: child, types: types) { return root }
    }
    return nil
  }

  /// Tests only.
  func resetForTesting() {
    reset()
    lock.lock()
    versionVerified = false
    warned = false
    onUnverifiedVersion = { message in NSLog("TugboatRN: %@", message) }
    lock.unlock()
  }
}
