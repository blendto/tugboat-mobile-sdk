#if canImport(UIKit)
import ObjectiveC
import UIKit

/// What a framework that draws plain UIKit views (React Native) tells the
/// adapter about them, through `TugboatAdapters`: a name for a view (a
/// `testID`), the role of a view class that draws text or images itself, and
/// views that must be masked. Nothing here is set unless the framework's
/// adapter sets it, so a SwiftUI app is unchanged.
enum HostViewSeams {
  private struct State {
    var nameProvider: ((UIView) -> String?)?
    var roleClassifier: ((AnyClass) -> TugboatViewRole?)?
    var maskClassifier: ((UIView) -> TugboatHostMask?)?
  }

  private static let state = Locked(State())
  private static var sensitiveKey: UInt8 = 0
  private static var listItemKey: UInt8 = 0

  static func setNameProvider(_ provider: ((UIView) -> String?)?) {
    state.withLock { $0.nameProvider = provider }
  }

  /// Also forgets the classes already classified, which the classifier may
  /// now decide differently.
  static func setRoleClassifier(_ classifier: ((AnyClass) -> TugboatViewRole?)?) {
    state.withLock { $0.roleClassifier = classifier }
    ViewKind.forgetClassifiedKinds()
  }

  /// The host's name for `view`, trimmed; nil when there is no provider or
  /// the name is blank. Main thread.
  static func name(of view: UIView) -> String? {
    guard let provider = state.withLock({ $0.nameProvider }), let name = provider(view) else { return nil }
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  static func setMaskClassifier(_ classifier: ((UIView) -> TugboatHostMask?)?) {
    state.withLock { $0.maskClassifier = classifier }
  }

  /// The host's mask answer for `view`, nil when there is no classifier or it
  /// has no opinion. Main thread. An answer only ever adds coverage.
  static func mask(of view: UIView) -> TugboatHostMask? {
    state.withLock({ $0.maskClassifier })?(view)
  }

  static func role(of cls: AnyClass) -> TugboatViewRole? {
    state.withLock({ $0.roleClassifier })?(cls)
  }

  static func markSensitive(_ view: UIView) {
    objc_setAssociatedObject(view, &sensitiveKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
  }

  static func isSensitive(_ view: UIView) -> Bool {
    (objc_getAssociatedObject(view, &sensitiveKey) as? Bool) == true
  }

  /// A list row's data index (React Native): stored on the row's native wrapper view, read when a
  /// path is built. nil, or a negative value, clears it.
  static func setListItemIndex(_ view: UIView, _ index: Int?) {
    let value = index.flatMap { $0 >= 0 ? NSNumber(value: $0) : nil }
    objc_setAssociatedObject(view, &listItemKey, value, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
  }

  static func listItemIndex(of view: UIView) -> Int? {
    (objc_getAssociatedObject(view, &listItemKey) as? NSNumber)?.intValue
  }
}
#endif
