#if canImport(UIKit)
import UIKit

/// The React Native branch of `AnchorResolver` (see `ReactNativePath`).
extension AnchorResolver {
  /// Tap evidence for a hit view when React Native identity is on.
  func reactNativeEvidence(
    hit: UIView, in window: UIWindow, settings: ReactNativeIdentity.Settings,
    rule: ReactNativePath.TargetRule = .tap
  ) -> TapEvidence {
    guard let resolution = ReactNativePath.resolve(hit: hit, in: window, settings: settings, rule: rule) else {
      return .failed(.noActionableCandidate)
    }
    screens.settle()
    // The route key is JavaScript's (`setScreen`), the same string as on Android; no view controller names it.
    let name = screens.visibleTop?.name.flatMap { $0.isEmpty ? nil : $0 }
    let routeKey = name ?? ReactNativeIdentity.rootRouteKey
    let routeConfidence: Confidence = name == nil ? .low : .high
    let node = resolution.target
    let structural = IdentityHash.fingerprint([(key: "routeKey", value: routeKey), (key: "path", value: resolution.path)])
    let ownName = node.name != nil
    let facts = ReactNativeAnchorFacts(node)
    return .anchor(
      TargetAnchor(
        widgetType: "UIView",
        role: facts.role,
        fingerprint: structural,
        confidence: Confidence.floor(routeConfidence, ownName ? .medium : .low),
        tagFingerprint: resolution.alias.map {
          IdentityHash.fingerprint([(key: "routeKey", value: routeKey), (key: "tag", value: $0)])
        },
        routeKey: routeKey,
        tag: resolution.alias,
        canonicalPath: resolution.path,
        relativePosition: AnchorResolver.relativePosition(of: node.view, in: window),
        enabled: facts.enabled,
        actions: facts.actions,
        toolkit: TargetAnchor.reactNativeToolkit))
  }
}

/// `role`, `enabled` and `actions` of a React Native target, in the vocabulary of the other adapters
/// (`button`, `textField`, `switch`, `scrollable`; `tap`, `input`, `scroll`).
private struct ReactNativeAnchorFacts {
  let role: String?
  let enabled: Bool?
  let actions: [String]

  init(_ node: ReactNativeNode) {
    let view = node.view
    let live = view.isUserInteractionEnabled && !view.accessibilityTraits.contains(.notEnabled)
    switch node.role {
    case .pressable?: (role, enabled, actions) = ("button", live, live ? ["tap"] : [])
    case .textInput?: (role, enabled, actions) = ("textField", live, live ? ["input"] : [])
    case .switchControl?: (role, enabled, actions) = ("switch", live, live ? ["tap"] : [])
    case .scrollable?: (role, enabled, actions) = ("scrollable", nil, ["scroll"])
    case .text?, .image?, .view?, .node?:
      (role, enabled, actions) = (nil, nil, [])
    case nil:
      // A view React Native does not manage (a UIKit control in a native header): the host's own vocabulary.
      let kind = ViewKind.of(view, insideHosting: false)
      if kind == .hosting {
        // A hosting view in a React Native tree is native chrome (on iOS 27 the navigation bar's back and
        // other bar buttons are hosted). A tap that ends there is a tap on a native control: `Host#<k>`,
        // `button`, `tap`, as Android's native header button is a clickable view with its host token.
        let live = view.isUserInteractionEnabled
        (role, enabled, actions) = ("button", live, live ? ["tap"] : [])
        break
      }
      (role, enabled, actions) = (kind.anchorRole(of: view), kind.isTarget ? ViewKind.isEnabled(view) : nil, kind.actions(of: view))
    }
  }
}
#endif
