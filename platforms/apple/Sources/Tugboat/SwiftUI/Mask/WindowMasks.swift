#if canImport(UIKit)
import UIKit

/// Mask geometry for a window under `allTextAndMedia` (native SDK note 2.1,
/// SwiftUI row, and 6.3). Runs on the main thread when the host handles
/// `capture.request`, just before the pixel capture. One walk over the
/// views (`ViewTree`), each view's own layers walked by `LayerWalk`.
///
/// The mask is the union of:
/// - text: `UILabel`, `UITextField`, `UITextView` (secure fields included);
/// - media: `UIImageView`;
/// - boxes, never looked inside: `WKWebView`, opaque renderers, app
///   representables and app-defined views inside hosting views, and any
///   SwiftUI platform view not verified for this iOS major;
/// - inside hosting views, the SwiftUI layers `LayerWalk` classifies;
/// - `.tugboatSensitive` frames: the marker's host, met in this same walk,
///   is masked by kind before any layer-allowlist decision, so a plain
///   colour fill the allowlist leaves visible is masked when marked;
/// - a view a host framework marked (`markSensitive`): its frame and the
///   frame of every visible view below it, drawn or not, even outside its
///   own frame.
///
/// - host answers: a framework adapter's `TugboatAdapters.setMaskClassifier`
///   is asked once per visited view, after the sensitive-mark check and before
///   the kind rules. `.text` and `.media` mask the view's frame, `.wholeView`
///   boxes its whole bounds, and none of them walks below; `.wholeFrame` masks
///   the whole frame. An answer only adds coverage.
///
/// The whole frame is masked (`MaskResult.fallback`) when the window has no
/// size, when it contains a hosting view and the iOS major has no verified
/// allowlist, when anything is animating, when the walk runs over its
/// budget, or when the host says `.wholeFrame` (`walkLimitExceeded`).
/// Hidden and transparent views are skipped with their subtrees; a
/// zero-size view only when it clips its subviews. Rectangles are clipped
/// to the window only, so a partly clipped view is over-masked, never
/// under-masked.
enum WindowMasks {
  static func compute(
    _ window: UIWindow,
    allowlist: LayerAllowlist? = LayerAllowlist.forMajor(LayerAllowlist.runningMajor),
    iOSMajor: Int = LayerAllowlist.runningMajor,
    level: TugboatConfig.MaskLevel = .allTextAndMedia
  ) -> MaskResult {
    guard window.bounds.width > 0, window.bounds.height > 0 else {
      return .wholeFrame(.noWindow)
    }
    var acc = MaskAccumulator(window: window)
    visit(ViewTree.node(window), allowlist: allowlist, iOSMajor: iOSMajor, level: level, into: &acc)
    return acc.result()
  }

  private static func visit(_ node: ViewNode, allowlist: LayerAllowlist?, iOSMajor: Int, level: TugboatConfig.MaskLevel, into acc: inout MaskAccumulator) {
    guard acc.spend() else { return }
    let view = node.view
    if node.kind == .sdkOwned || (view !== acc.window && ViewTree.isInvisibleForMasks(view)) {
      return
    }
    if let keys = view.layer.animationKeys(), !keys.isEmpty {
      acc.fail(.animating)
      return
    }
    guard maskOrWalk(node, allowlist: allowlist, iOSMajor: iOSMajor, level: level, into: &acc) else { return }
    for child in ViewTree.children(of: node) {
      visit(child, allowlist: allowlist, iOSMajor: iOSMajor, level: level, into: &acc)
    }
  }

  /// Masks `node` as a box, or walks its own layers; true when its subviews
  /// still need visiting.
  private static func maskOrWalk(_ node: ViewNode, allowlist: LayerAllowlist?, iOSMajor: Int, level: TugboatConfig.MaskLevel, into acc: inout MaskAccumulator) -> Bool {
    let view = node.view
    // A view the host framework marked: masked at its frame and at the frame of
    // every visible view below it (a React Native view does not clip, so a
    // child can be drawn outside its parent's frame), and its subtree is still
    // walked, so a child keeps the mask it would have had unmarked.
    if HostViewSeams.isSensitive(view) {
      acc.stats.sensitiveViews += 1
      acc.add(view: view)
      addSubtreeFrames(of: view, into: &acc)
    }
    // The host framework's answer (`TugboatAdapters.setMaskClassifier`). It only
    // adds coverage, and what it answers for is not walked further.
    if let answer = HostViewSeams.mask(of: view) {
      switch answer {
      case .wholeFrame:
        acc.fail(.walkLimitExceeded)
      case .wholeView:
        // The host could not place a mask here: the view's bounds, reported as `walkExhausted`.
        acc.stats.failClosedViews += 1
        acc.stats.hostWholeViews += 1
        acc.addBox(view: view)
        // A React Native view does not clip: a child can be drawn outside the
        // bounds (a zero-height anchor), so box every visible view below as well.
        addSubtreeFrames(of: view, into: &acc)
      case .text:
        // Below `allTextAndMedia`'s text rule only a secure input is masked: other text is left
        // visible and the walk goes on below, where the editable field a text input wraps is met.
        guard masksText(level) else { return true }
        acc.stats.uiKitText += 1
        acc.add(view: view)
      case .media:
        guard masksMedia(level) else { return true }
        acc.stats.uiKitImages += 1
        acc.add(view: view)
      }
      return false
    }
    switch node.kind {
    case .sensitiveMarker:
      acc.stats.sensitiveViews += 1
      acc.add(view: view)
      return false
    case .webView, .representable, .renderer:
      return box(view, node.kind, into: &acc)
    case .textInput:
      guard masksText(level) || isSecureInput(view) else { return false }
      acc.stats.uiKitText += 1
      acc.add(view: view)
      return false
    case .label:
      guard masksText(level) else { return true }
      acc.stats.uiKitText += 1
      acc.add(view: view)
      return false
    case .image:
      guard masksMedia(level) else { return true }
      acc.stats.uiKitImages += 1
      acc.add(view: view)
      return false
    case .hosting:
      guard let allowlist = allowlist else {
        acc.fail(.unverifiedLayerAllowlist(iOSMajor: iOSMajor))
        return false
      }
      acc.stats.hostingViews += 1
      LayerWalk(classify: allowlist, level: level).walk(view, into: &acc)
      return true
    case .internalPlatformView:
      guard let allowlist = allowlist, allowlist.walksPlatformView(String(reflecting: type(of: view))) else {
        return box(view, .representable, into: &acc)
      }
      LayerWalk(classify: allowlist, level: level).walk(view, into: &acc)
      return true
    case .cell, .scrollView, .control, .named, .other, .sdkOwned:
      LayerWalk(classify: node.insideHosting ? allowlist : nil, level: level).walk(view, into: &acc)
      return true
    }
  }

  /// The `text` dimension: every text view and editable field (`allTextAndMedia`, `allText`).
  static func masksText(_ level: TugboatConfig.MaskLevel) -> Bool {
    switch level {
    case .allTextAndMedia, .allText: return true
    case .sensitiveInputsOnly: return false
    }
  }

  /// The `media` dimension: images (`allTextAndMedia` only).
  static func masksMedia(_ level: TugboatConfig.MaskLevel) -> Bool {
    switch level {
    case .allTextAndMedia: return true
    case .allText, .sensitiveInputsOnly: return false
    }
  }

  /// A secure input (native SDK contract note, Levels): an editable field that obscures its value,
  /// or whose keyboard or content type is an email address or a phone number (a password content
  /// type counts too). A view that is not an editable field is not one.
  static func isSecureInput(_ view: UIView) -> Bool {
    let traits: UITextInputTraits
    if let field = view as? UITextField {
      traits = field
    } else if let text = view as? UITextView {
      traits = text
    } else {
      return false
    }
    if traits.isSecureTextEntry == true { return true }
    switch traits.keyboardType ?? .default {
    case .emailAddress, .phonePad, .namePhonePad: return true
    default: break
    }
    switch traits.textContentType {
    case .some(.emailAddress), .some(.telephoneNumber), .some(.password), .some(.newPassword): return true
    default: return false
    }
  }

  /// Masks the frame of every visible view below `view`, whatever its class.
  private static func addSubtreeFrames(of view: UIView, into acc: inout MaskAccumulator) {
    for child in view.subviews {
      guard acc.spend() else { return }
      if ViewTree.isInvisibleForMasks(child) { continue }
      acc.add(view: child)
      addSubtreeFrames(of: child, into: &acc)
    }
  }

  private static func box(_ view: UIView, _ kind: ViewKind, into acc: inout MaskAccumulator) -> Bool {
    acc.stats.failClosedViews += 1
    switch kind {
    case .webView: acc.stats.webViewBoxes += 1
    case .renderer: acc.stats.rendererBoxes += 1
    default:
      acc.stats.representableBoxes += 1
      // A representable that wraps a web view is reported as one too.
      if view.subviews.contains(where: { ViewKind.of($0, insideHosting: true) == .webView }) {
        acc.stats.webViewBoxes += 1
      }
    }
    acc.addBox(view: view)
    return false
  }
}
#endif
