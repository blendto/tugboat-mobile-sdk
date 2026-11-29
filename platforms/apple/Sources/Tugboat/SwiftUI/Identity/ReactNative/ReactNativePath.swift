#if canImport(UIKit)
import UIKit

/// React Native identity on iOS (`docs/design/capture-and-fingerprint.md`, "React Native
/// canonicalization"). Off until the React Native adapter turns it on with
/// `TugboatAdapters.setReactNativeIdentity`; then a tap resolves by walking the native view tree
/// under the React Native root with the shared grammar, and never reads text or labels.
enum ReactNativeIdentity {
  struct Settings: Equatable {
    /// `identity.testIdInPath`: off, every `testID` counts as absent.
    var testIdInPath: Bool
  }

  private static let state = Locked<Settings?>(nil)

  static var settings: Settings? {
    state.withLock { $0 }
  }

  static func set(_ settings: Settings?) {
    state.withLock { $0 = settings }
  }

  static let modalWindowSegment = "Window#modal"
  static let rootRouteKey = "rn:root"
}

/// One view of a lineage, as the grammar sees it.
struct ReactNativeNode {
  let view: UIView
  /// The role token when React Native manages the view.
  let role: ReactNativeRole?
  /// The host token (UIKit vocabulary) of a view React Native does not manage, when kept.
  let hostToken: String?
  /// The usable `testID`, nil when absent, unusable, or `identity.testIdInPath` is off.
  let name: String?
  /// Untagged internals of a component: no segment, no ordinal; a hit on it is a hit on the component.
  let isTransparent: Bool

  var token: String? { role?.rawValue ?? hostToken }

  var isKept: Bool {
    if isTransparent { return false }
    if let role = role { return role.isKeptAlways || name != nil }
    return hostToken != nil
  }

  /// The full token (role or host token, and name): what ordinals count.
  var key: String {
    guard let token = token else { return "" }
    return name.map { token + "#" + ReactNativeTestID.escaped($0) } ?? token
  }
}

/// A tap's target and its path, before the route is attached.
struct ReactNativeResolution {
  let target: ReactNativeNode
  /// Segments joined with `/`, with the `Window#modal` segment first when it applies.
  let path: String
  /// The nearest usable `testID` at or above the target: the alias.
  let alias: String?
  let isModal: Bool
}

/// Builds React Native paths from the native view tree.
///
/// - **Surface.** The main surface is the React Native root (the window's root view controller's view)
///   and anything under it that is not inside a presented view controller. A target elsewhere (inside a
///   presented controller's view, as React Native's `Modal` is, or in another window) is in the modal
///   surface: its path starts with `Window#modal` and is relative to that controller's view (else the
///   window's root view controller's view).
/// - **Segments.** `Token#<testID>`, `Token#<testID>#<n>` for later repeats of one name in one scope,
///   or `Token#<ordinal>` (0-based), for each kept view between the root and the target. Ordinals count
///   the kept views with the same full token under the same nearest kept ancestor (or the root), in
///   subview order. A view that is not a React Native view keeps its UIKit host token and rules.
/// - **Excluded** with its subtree: hidden, transparent, zero-size, SDK-owned.
/// - **Target.** The nearest `Pressable`, `TextInput` or `Switch` at or above the hit view; else the
///   nearest kept view; else none.
enum ReactNativePath {
  /// Which node of the lineage is the anchor's target.
  enum TargetRule {
    /// A tap: the nearest `Pressable`, `TextInput` or `Switch` at or above the hit, else the nearest kept view.
    case tap
    /// A view's own component (a scrollable at scroll start): the nearest kept view at or above it, even
    /// when an accessible `Pressable` is further up.
    case component
  }

  /// Resolves a hit at `hit` in `window`, or nil when the tap has no target.
  static func resolve(
    hit: UIView, in window: UIWindow, settings: ReactNativeIdentity.Settings, rule: TargetRule = .tap
  ) -> ReactNativeResolution? {
    let surface = surface(of: hit, in: window)
    let chain = lineage(from: surface.root, to: hit, settings: settings)
    guard let index = targetIndex(in: chain, rule: rule) else { return nil }
    let target = chain[index]
    let alias = settings.testIdInPath ? chain[...index].reversed().compactMap { $0.name }.first : nil
    var segments: [String] = surface.isModal ? [ReactNativeIdentity.modalWindowSegment] : []
    var scope = surface.root
    var scopeTagged: ReactNativeRole?
    var tagged: ReactNativeRole?
    for node in chain[...index] {
      if node.isKept, let token = node.token {
        let ordinal = ordinal(of: node, in: scope, tagged: scopeTagged, settings: settings)
        segments.append(segment(token: token, name: node.name, ordinal: ordinal))
        scope = node.view
        scopeTagged = node.role ?? tagged
      }
      tagged = node.role ?? tagged
    }
    return ReactNativeResolution(target: target, path: segments.joined(separator: "/"), alias: alias, isModal: surface.isModal)
  }

  // MARK: Surface

  struct Surface {
    let root: UIView
    let isModal: Bool
  }

  static func surface(of hit: UIView, in window: UIWindow) -> Surface {
    var view: UIView? = hit
    var depth = 0
    while let current = view, current !== window, depth < ViewTree.maxDepth {
      if let controller = current.next as? UIViewController, controller.view === current,
        controller.parent == nil, controller.presentingViewController != nil
      {
        return Surface(root: current, isModal: true)
      }
      view = current.superview
      depth += 1
    }
    let root = window.rootViewController?.viewIfLoaded ?? window
    return Surface(root: hit.isDescendant(of: root) ? root : window, isModal: !isMainWindow(window))
  }

  /// The window the app's normal content lives in: the lowest `UIWindow` at the normal level of its scene.
  private static func isMainWindow(_ window: UIWindow) -> Bool {
    guard let main = window.windowScene?.windows.first(where: { $0.windowLevel == .normal && !$0.isHidden }) else {
      return window.windowLevel <= .normal
    }
    return main === window
  }

  // MARK: Nodes

  static func node(
    _ view: UIView, taggedAbove: ReactNativeRole?, settings: ReactNativeIdentity.Settings
  ) -> ReactNativeNode {
    if let role = ReactNativeViews.role(of: view) {
      let name = settings.testIdInPath ? ReactNativeTestID.usable(ReactNativeViews.rawTestID(of: view)) : nil
      return ReactNativeNode(view: view, role: role, hostToken: nil, name: name, isTransparent: false)
    }
    if let above = taggedAbove, above.ownsUntaggedViews {
      return ReactNativeNode(view: view, role: nil, hostToken: nil, name: nil, isTransparent: true)
    }
    let kind = ViewKind.of(view, insideHosting: false)
    let host = kind == .named ? nil : kind.token
    return ReactNativeNode(view: view, role: nil, hostToken: host, name: nil, isTransparent: false)
  }

  private static func isExcluded(_ view: UIView) -> Bool {
    ViewTree.isExcludedFromIdentity(ViewNode(view, insideHosting: false))
  }

  /// The nodes from just below `root` down to `hit`, cut before the first excluded view.
  private static func lineage(
    from root: UIView, to hit: UIView, settings: ReactNativeIdentity.Settings
  ) -> [ReactNativeNode] {
    var views: [UIView] = []
    var current: UIView? = hit
    while let view = current, view !== root, views.count < ViewTree.maxDepth {
      views.append(view)
      current = view.superview
    }
    guard current === root else { return [] }
    var nodes: [ReactNativeNode] = []
    var tagged: ReactNativeRole?
    for view in views.reversed() {
      if isExcluded(view) { break }
      let node = node(view, taggedAbove: tagged, settings: settings)
      nodes.append(node)
      tagged = node.role ?? tagged
    }
    return nodes
  }

  private static func targetIndex(in chain: [ReactNativeNode], rule: TargetRule) -> Int? {
    if rule == .component { return chain.lastIndex(where: { $0.isKept }) }
    // A hit on a transparent view is a hit on the component around it: both rules skip it.
    if let index = chain.lastIndex(where: { !$0.isTransparent && $0.role?.isTapTarget == true }) { return index }
    return chain.lastIndex(where: { $0.isKept })
  }

  // MARK: Segments

  private static func segment(token: String, name: String?, ordinal: (index: Int, repeats: Int)) -> String {
    let escaped = name.map { ReactNativeTestID.escaped($0) }
    guard let escaped = escaped else { return "\(token)#\(ordinal.index)" }
    return ordinal.repeats == 0 ? "\(token)#\(escaped)" : "\(token)#\(escaped)#\(ordinal.repeats)"
  }

  /// How many kept views with `node`'s full token precede it under `scope`, in subview order. Named
  /// repeats are counted in `repeats`; unnamed ones in `index` (the unnamed ordinal, 0-based).
  private static func ordinal(
    of node: ReactNativeNode, in scope: UIView, tagged: ReactNativeRole?, settings: ReactNativeIdentity.Settings
  ) -> (index: Int, repeats: Int) {
    var preceding = 0
    _ = countPreceding(
      below: scope, tagged: tagged, depth: 0, until: node, key: node.key, settings: settings, into: &preceding)
    return node.name == nil ? (preceding, 0) : (0, preceding)
  }

  private static func countPreceding(
    below parent: UIView, tagged: ReactNativeRole?, depth: Int, until target: ReactNativeNode, key: String,
    settings: ReactNativeIdentity.Settings, into count: inout Int
  ) -> Bool {
    guard depth < ViewTree.maxDepth else { return false }
    for child in parent.subviews where !isExcluded(child) {
      let node = node(child, taggedAbove: tagged, settings: settings)
      if node.isKept {
        if child === target.view { return true }
        if node.key == key { count += 1 }
      } else if countPreceding(
        below: child, tagged: node.role ?? tagged, depth: depth + 1, until: target, key: key, settings: settings,
        into: &count)
      {
        return true
      }
    }
    return false
  }
}
#endif
