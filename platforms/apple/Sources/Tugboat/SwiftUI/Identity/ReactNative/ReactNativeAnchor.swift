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
    // The route key is JavaScript's, the same string as on Android; no view controller names it: the
    // route of the nearest screen marker above the target (a tab bar keeps the route that encloses it),
    // else the focused route.
    let marked = ReactNativeViews.markedRoute(above: resolution.target.view) { HostNavigation.shared.routePath(forKey: $0) }
    let name = marked ?? screens.visibleTop?.name.flatMap { $0.isEmpty ? nil : $0 }
    let routeKey = name ?? ReactNativeIdentity.rootRouteKey
    let routeConfidence: Confidence = name == nil ? .low : .high
    let node = resolution.target
    let structural = IdentityHash.fingerprint([(key: "routeKey", value: routeKey), (key: "path", value: resolution.path)])
    // Medium for a usable testID of its own or a target inside a hinted list row (the path has an `[item:N]`).
    let pathConfidence: Confidence = node.name != nil || resolution.hasListItem ? .medium : .low
    let facts = ReactNativeAnchorFacts(node)
    return .anchor(
      TargetAnchor(
        widgetType: "UIView",
        role: facts.role,
        fingerprint: structural,
        confidence: Confidence.floor(routeConfidence, pathConfidence),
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
      (role, enabled, actions) = (kind.anchorRole(of: view), kind.isTarget ? ViewKind.isEnabled(view) : nil, kind.actions(of: view))
    }
  }
}
#endif
