#if canImport(UIKit)
import ObjectiveC
import UIKit

/// The portable React Native role tokens (`docs/design/capture-and-fingerprint.md`,
/// "React Native canonicalization"). The raw values are the contract.
enum ReactNativeRole: String {
  case textInput = "TextInput"
  case switchControl = "Switch"
  case scrollable = "Scrollable"
  case image = "Image"
  case text = "Text"
  case pressable = "Pressable"
  case view = "View"
  case node = "Node"

  /// A tap target: the first thing a tap resolves to above the hit view.
  var isTapTarget: Bool {
    self == .pressable || self == .textInput || self == .switchControl
  }

  /// Kept in paths whether or not it has a `testID`; `View` and `Node` need a usable one.
  var isKeptAlways: Bool {
    self != .view && self != .node
  }

  /// A component whose untagged UIKit internals are part of it (`RCTUITextField`, `UISwitch`,
  /// the image view, `RCTEnhancedScrollView` and its container, the paragraph's text view).
  var ownsUntaggedViews: Bool {
    switch self {
    case .textInput, .switchControl, .image, .text, .scrollable: return true
    case .pressable, .view, .node: return false
    }
  }
}

/// What the Swift host knows about React Native's iOS views without linking React Native: classes
/// by name. A view is a React Native view when React Native manages it, that is, when it is an
/// `RCTViewComponentView` (every Fabric component view, which is what carries the React tag).
/// Checked against the 0.88.1 sources: `RCTTextInputComponentView`, `RCTSwitchComponentView`,
/// `RCTScrollViewComponentView`, `RCTImageComponentView` and `RCTParagraphComponentView` are the
/// component views of `TextInput`, `Switch`, `ScrollView`, `Image` and `Text`; `RCTViewComponentView`
/// itself is `View` (and so is `Pressable`'s view); every other subclass (safe area, activity
/// indicator, modal host, pull to refresh, `react-native-screens`, `react-native-svg`, maps) is `Node`.
/// A table change changes fingerprints and follows the schema rule in the design note.
enum ReactNativeViews {
  private enum ClassRole {
    case notReact
    case fixed(ReactNativeRole)
    case plain
    case other
  }

  private static let baseClassName = "RCTViewComponentView"
  private static let fixedClasses: [(name: String, role: ReactNativeRole)] = [
    ("RCTTextInputComponentView", .textInput),
    ("RCTSwitchComponentView", .switchControl),
    ("RCTScrollViewComponentView", .scrollable),
    ("RCTImageComponentView", .image),
    ("RCTParagraphComponentView", .text),
  ]

  private static let cache = Locked([ObjectIdentifier: ClassRole]())

  /// The React Native module's `<Tugboat.Sensitive>` view, by class name: a mask that identity never names.
  private static let markClassName = "TugboatSensitiveViewComponentView"

  static func isMark(_ view: UIView) -> Bool {
    guard let mark = NSClassFromString(markClassName) else { return false }
    return view.isKind(of: mark)
  }

  /// The role token of `view`, or nil when it is not a React Native view. A view that is none of the
  /// fixed classes and is an accessibility element is a `Pressable` (React Native has no separate
  /// button host); `Text`, `Switch` and the others come first in the precedence.
  static func role(of view: UIView) -> ReactNativeRole? {
    switch classRole(type(of: view)) {
    case .notReact: return nil
    case .fixed(let role): return role
    case .plain: return view.isAccessibilityElement ? .pressable : .view
    case .other: return view.isAccessibilityElement ? .pressable : .node
    }
  }

  private static func classRole(_ cls: AnyClass) -> ClassRole {
    let key = ObjectIdentifier(cls)
    if let cached = cache.withLock({ $0[key] }) { return cached }
    let computed = computeRole(cls)
    cache.withLock { $0[key] = computed }
    return computed
  }

  private static func computeRole(_ cls: AnyClass) -> ClassRole {
    guard let base = NSClassFromString(baseClassName), isSubclass(cls, of: base) else { return .notReact }
    for entry in fixedClasses {
      if let fixed = NSClassFromString(entry.name), isSubclass(cls, of: fixed) { return .fixed(entry.role) }
    }
    return cls == base ? .plain : .other
  }

  private static func isSubclass(_ cls: AnyClass, of base: AnyClass) -> Bool {
    var current: AnyClass? = cls
    while let candidate = current {
      if candidate == base { return true }
      current = class_getSuperclass(candidate)
    }
    return false
  }

  /// The `testID` as React Native set it: on `accessibilityElement`, which is the view itself except
  /// for the components that wrap a UIKit view (`TextInput`, `Switch`, `Image`), where it is that
  /// inner view. Raw, untrimmed; nil when empty.
  static func rawTestID(of view: UIView) -> String? {
    let element = accessibilityElement(of: view) ?? view
    if let id = element.accessibilityIdentifier, !id.isEmpty { return id }
    if element !== view, let id = view.accessibilityIdentifier, !id.isEmpty { return id }
    return nil
  }

  /// The `nativeID` prefix of the view `Tugboat.screenLayout` puts around each screen.
  static let routeMarkerPrefix = "tugboat-route:"
  private static let nativeIdSelector = NSSelectorFromString("nativeId")

  /// The route key `view` marks (its `nativeID` after `routeMarkerPrefix`), nil for any other view.
  /// Read only: a marker has no `testID`, so it is neither a path segment nor a kept view.
  static func routeKey(of view: UIView) -> String? {
    guard role(of: view) != nil, view.responds(to: nativeIdSelector),
      let id = view.perform(nativeIdSelector)?.takeUnretainedValue() as? String,
      id.hasPrefix(routeMarkerPrefix), id.count > routeMarkerPrefix.count
    else { return nil }
    return String(id.dropFirst(routeMarkerPrefix.count))
  }

  /// The route path of the nearest screen marker at or above `view` that names a route the host
  /// reported; nil with no marker or an unknown key.
  static func markedRoute(above view: UIView, routePath: (String) -> String?) -> String? {
    var current: UIView? = view
    while let candidate = current {
      if let key = routeKey(of: candidate), let path = routePath(key) { return path }
      current = candidate.superview
    }
    return nil
  }

  private static let accessibilityElementSelector = NSSelectorFromString("accessibilityElement")

  private static func accessibilityElement(of view: UIView) -> UIView? {
    guard view.responds(to: accessibilityElementSelector) else { return nil }
    return view.perform(accessibilityElementSelector)?.takeUnretainedValue() as? UIView
  }
}
#endif
