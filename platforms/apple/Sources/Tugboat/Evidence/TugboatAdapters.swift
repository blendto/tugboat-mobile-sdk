import Foundation

/// What an HTTP-client adapter in this repository (`TugboatAlamofire`)
/// needs besides the public network-call API. SPI, not for app code:
/// `@_spi(TugboatAdapters) import Tugboat`.
@_spi(TugboatAdapters)
public enum TugboatAdapters {
  /// Whether a call begun now would be recorded: a session is running and
  /// takes evidence. Adapters check it before running the app's route
  /// resolver, as `tugboat_dio` does.
  public static var isAcceptingEvidence: Bool {
    EvidenceChannel.shared.admit() != nil
  }

  /// `Tugboat.beginNetworkCall(method:route:)`, on every platform.
  public static func beginNetworkCall(method: String, route: String?) -> TugboatNetworkCall {
    TugboatNetworkCall.begin(method: method, route: route, channel: .shared)
  }

  /// `beginNetworkCall(method:route:)` for a call whose error body is kept only
  /// when `errorBodyDenyUrls` and `errorBodyUrls` allow every URL it went
  /// through (BLE-623; the rules are those of `Tugboat.instrumentedSession`).
  /// Finish it with `complete(_:statusCode:attemptCount:errorResponseBody:requestUrls:)`.
  public static func beginNetworkCall(
    method: String, route: String?, errorBodyDenyUrls: [String], errorBodyUrls: [String]?
  ) -> TugboatNetworkCall {
    TugboatNetworkCall.begin(
      method: method, route: route, channel: .shared,
      urlRules: ErrorBodyUrlRules(denyUrls: errorBodyDenyUrls, urls: errorBodyUrls))
  }

  /// The error-body URL lists from untyped option values (React Native's
  /// `networkErrorBodyDenyUrls` / `networkErrorBodyUrls`). Unset lists restrict
  /// nothing. A value that is not an array of strings fails closed: `urls` is
  /// empty, so no body is kept, and `malformed` is true (the host warns once).
  public static func errorBodyUrlOptions(
    denyUrls: Any?, urls: Any?
  ) -> (denyUrls: [String], urls: [String]?, malformed: Bool) {
    ErrorBodyUrlRules.options(denyUrls: denyUrls, urls: urls)
  }

  /// Completes a call begun with error-body URL rules. `requestUrls` are the
  /// request URL and every redirect hop; only each one's host and path are
  /// read. A nil URL, or an empty list, cannot be judged, so no body is kept.
  public static func complete(
    _ call: TugboatNetworkCall, statusCode: Int?, attemptCount: Int?, errorResponseBody: Any?, requestUrls: [URL?]
  ) {
    call.complete(
      statusCode: statusCode, attemptCount: attemptCount, errorResponseBody: errorResponseBody,
      requestUrls: RequestHostPath.all(requestUrls))
  }

  /// The resolver's route, trimmed as Dart's `String.trim`; nil when it
  /// returns nil or an empty route, or throws.
  public static func route(for request: URLRequest, _ resolver: TugboatRouteResolver) -> String? {
    NetworkRoute.resolve(resolver, request)
  }

  /// The error body for `complete(errorResponseBody:)` from the response
  /// bytes (evidence-messages.md section 4.5): only the first 65,537 are
  /// read. JSON text when complete and `contentType` is JSON, otherwise
  /// text. Empty bytes give an empty text body (none for JSON).
  public static func errorResponseBody(bytes: Data, contentType: String?) -> Any? {
    HTTPErrorBody.body(bytes: bytes, contentType: contentType)
  }

  /// Tests only: until `close()`, evidence goes to `sink` as the engine
  /// message type and its input JSON (what the engine would receive), on
  /// the main thread, instead of to the running session.
  public static func tapEvidenceForTesting(
    _ sink: @escaping (_ type: String, _ inputJSON: String) -> Void
  ) -> TugboatEvidenceTap {
    let tap = TapSink(sink)
    return TugboatEvidenceTap(restore: EvidenceChannel.shared.tap(tap))
  }
}

/// An open `TugboatAdapters.tapEvidenceForTesting` tap.
@_spi(TugboatAdapters)
public final class TugboatEvidenceTap {
  private let restore: () -> Void

  init(restore: @escaping () -> Void) {
    self.restore = restore
  }

  /// Puts the previous evidence path back.
  public func close() {
    restore()
  }
}

private final class TapSink: EvidenceSink {
  private let sink: (String, String) -> Void

  init(_ sink: @escaping (String, String) -> Void) {
    self.sink = sink
  }

  var isRunning: Bool { true }

  func postEvidence(type: String, inputJSON: String, at: HostTime) {
    sink(type, inputJSON)
  }
}

/// What a view class draws for itself, for a framework whose text and images
/// are not `UILabel` and `UIImageView` (React Native's paragraph and image
/// views): the screenshot masks it whole.
@_spi(TugboatAdapters)
public enum TugboatViewRole {
  case text
  case image
}

/// What a host framework says a view it owns must be masked as, when the
/// adapter cannot know it from the view's class alone (React Native: a view
/// whose pixels are native, or a screen whose masks are missing). An answer
/// only adds coverage; it never removes a mask the Swift host would add.
@_spi(TugboatAdapters)
public enum TugboatHostMask {
  /// The view draws text: masked at its frame, subviews not walked.
  case text
  /// The view draws media (an image, a vector view): masked at its frame, subviews not walked.
  case media
  /// The view and everything below it: masked over the view's whole bounds, subviews not walked.
  case wholeView
  /// The host cannot say what is on screen: the whole frame is masked
  /// (reported as `walkExhausted`).
  case wholeFrame
}

// MARK: - Errors from their parts (React Native)

@_spi(TugboatAdapters)
extension TugboatAdapters {
  /// One exception of an error a host adapter records from its parts: the
  /// runtime's `type` name (`TypeError`), its message (`value`, nil for none)
  /// and its stack in the runtime's own text form (`rawStack`, sent as
  /// `stacktrace.raw`; nil for none). Nothing is bounded here: the SDK cuts
  /// the message and the stack as `Tugboat.captureException` does.
  public struct ExceptionPart {
    public let type: String
    public let value: String?
    public let rawStack: String?

    public init(type: String, value: String?, rawStack: String?) {
      self.type = type
      self.value = value
      self.rawStack = rawStack
    }
  }

  /// Records an error from its parts, for a runtime whose errors are not
  /// Swift errors or `NSException`s (React Native's JavaScript errors).
  /// `exceptions` are the thrown one first, then its causes; only the first 11
  /// are sent (the engine keeps 10 and counts the cut). Each carries
  /// `mechanism` (`manual`, `js_global`, `unhandled_rejection`, ...) and
  /// `handled`. `fatal`: the error ends the process (`level: fatal`); with
  /// `errorTracking.autocapture` on it is written to disk synchronously and
  /// goes through the durable outbox, as an uncaught `NSException` does,
  /// before this returns, so call it before the runtime ends the process.
  /// `buildId` nil or blank is the host's (the main executable's UUID).
  /// Messages follow `errorTracking.messages`; `properties` are bounded as
  /// `Tugboat.captureException`'s. Records nothing while no session runs.
  /// Any thread; never throws.
  public static func captureException(
    _ exceptions: [ExceptionPart], mechanism: String, handled: Bool, fatal: Bool, buildId: String?,
    properties: [String: Any]?
  ) {
    let entries = exceptions.prefix(ErrorMessages.maxExceptionsSent).map {
      ErrorMessages.Exception(type: $0.type, value: $0.value, mechanism: mechanism, handled: handled, stack: $0.rawStack)
    }
    ErrorTracker.shared.capture(parts: Array(entries), fatal: fatal, buildId: buildId, properties: properties)
  }

  /// An uncaught `NSException` `filter` returns true for is passed on to the
  /// handler before Tugboat's without being recorded: React Native raises a
  /// fatal JavaScript error, which its adapter already recorded, as an
  /// `RCTFatalException`. Nil clears it. Any thread.
  public static func setUncaughtExceptionFilter(_ filter: ((NSException) -> Bool)?) {
    ErrorTracker.shared.uncaughtFilter.withLock { $0 = filter }
  }
}

#if canImport(UIKit)
import UIKit

/// Seams for the React Native adapter (`@tugboat-ai/react-native`), which draws
/// plain UIKit views and names its own screens. Nothing here changes an app
/// that does not call it. Any thread: `setScreen` and `setHostNamesScreens` hop to
/// the main thread themselves, and the rest keep their state under a lock.
@_spi(TugboatAdapters)
extension TugboatAdapters {
  /// Names the current screen, as `.tugboatScreen` does for a SwiftUI one:
  /// an `instanceId` not seen before is a push, one already on the stack is
  /// a pop back to it, and `name` is the route key of every target below.
  /// Any thread; the work runs on the main thread in call order. Kept while
  /// no session runs, so the next session's `session_start` starts from it.
  public static func setScreen(name: String, instanceId: String) {
    let run = {
      ScreenTracker.shared.appeared(instanceId: instanceId, name: name)
    }
    if Thread.isMainThread {
      run()
    } else {
      DispatchQueue.main.async(execute: run)
    }
  }

  /// The host reports its own navigation (React Native, from the container
  /// state). `factsJSON` is a JSON array of engine `navigation` fact inputs
  /// (stateful-engine.md 8.1) to send now; they are dropped when no session
  /// runs. `seedsJSON` is a JSON array of `session_start` facts for every
  /// navigator, the visible chain last: kept, and replayed at every session
  /// start (an activation, a restart), so the session has its stack whenever it
  /// begins. `focusedRoute` is the route every tap anchor is rooted at
  /// (`rn:root` until set). Needs `setHostNamesScreens(true)`. Any thread; the
  /// work runs on the main thread in call order.
  public static func reportNavigation(factsJSON: String, seedsJSON: String, focusedRoute: String?) {
    reportNavigation(factsJSON: factsJSON, seedsJSON: seedsJSON, focusedRoute: focusedRoute, routePathsJSON: nil)
  }

  /// As `reportNavigation(factsJSON:seedsJSON:focusedRoute:)`, and `routePathsJSON` is a JSON object of
  /// route key to route path for the host's screen markers (React Native: a view with the `nativeID`
  /// `tugboat-route:<route key>`, from `Tugboat.screenLayout`). A tap is rooted at the route of the
  /// nearest marker above the hit view, and at `focusedRoute` when none encloses it, so a tab bar or a
  /// JS header keeps the route that encloses it. The marker is only read: no path segment, no kept view.
  public static func reportNavigation(
    factsJSON: String, seedsJSON: String, focusedRoute: String?, routePathsJSON: String?
  ) {
    let run = {
      HostNavigation.shared.report(
        factsJSON: factsJSON, seedsJSON: seedsJSON, focusedRoute: focusedRoute, routePathsJSON: routePathsJSON)
    }
    if Thread.isMainThread {
      run()
    } else {
      DispatchQueue.main.async(execute: run)
    }
  }

  /// `Tugboat.restart()` for a new JavaScript context whose `start` configuration names `maskLevel`: the new
  /// session, and every later one, masks at that level (a repeated `Tugboat.start` is ignored, so a reload
  /// would otherwise keep the first level). Nothing else of the configuration changes. While dormant nothing
  /// restarts and the level applies to the next session. Any thread; never throws.
  public static func restartWithMaskLevel(_ maskLevel: TugboatConfig.MaskLevel) {
    Tugboat.restart(maskLevel: maskLevel)
  }

  /// Forgets what `reportNavigation` kept (a new JavaScript context starts
  /// over). Any thread; the change runs on the main thread in call order.
  public static func clearHostNavigation() {
    let run = { HostNavigation.shared.clear() }
    if Thread.isMainThread {
      run()
    } else {
      DispatchQueue.main.async(execute: run)
    }
  }

  /// Installs (or, with nil, removes) where the scene inventory comes from. The
  /// host then sends the source's inventory after each captured frame and runs
  /// the engine's settled re-sample with it, for sessions that start afterwards:
  /// a session already running keeps the source it started with, so install it
  /// before `Tugboat.start` (or call `Tugboat.restart()` after). Any thread;
  /// the change runs on the main thread in call order.
  public static func setSceneInventorySource(_ source: SceneInventorySource?) {
    let run = {
      TugboatRuntime.sceneInventorySource = source
    }
    if Thread.isMainThread {
      run()
    } else {
      DispatchQueue.main.async(execute: run)
    }
  }

  /// Posts a `scene.inventory` to the running session, for a source that
  /// cannot answer on the main thread (`SceneInventorySource.sampleInventory`
  /// returned nil). `resample: false` is the first inventory of a captured
  /// frame, which arms the engine's watch: include the `trigger` the request
  /// gave. `resample: true` answers a `scene.sample`: the host marks it and
  /// drops its `trigger`; the engine ignores it when it asked for none or the
  /// answer came too late. Any thread; nothing is sent when no session runs
  /// or `inputJSON` is not a JSON object.
  public static func sendSceneInventory(_ inputJSON: String, resample: Bool = false) {
    guard let generation = EvidenceChannel.shared.admit(),
      let input = resample
        ? SceneWatcher.markedResample(inputJSON) : SceneWatcher.markedInitial(inputJSON, trigger: nil)
    else { return }
    EvidenceChannel.shared.submit(
      type: HostMessages.sceneInventory, inputJSON: input, at: EvidenceChannel.shared.now(), generation: generation)
  }

  /// The app names its own screens with `setScreen` (React Native): the first
  /// screen named in a session is its initial route (`session_start`, with a
  /// frame of its own), as in Flutter, not a push. Off by default. Any thread;
  /// call before `Tugboat.start`.
  public static func setHostNamesScreens(_ enabled: Bool) {
    let run = { ScreenTracker.shared.seedsFirstScreen = enabled }
    if Thread.isMainThread {
      run()
    } else {
      DispatchQueue.main.async(execute: run)
    }
  }

  /// A name for a view that is not a UIKit control (a React Native `testID`,
  /// its `accessibilityIdentifier`): a view with a name is a tap target and a
  /// path segment (`Named#<ordinal>`), and the name is the anchor's tag, so
  /// its `tagFingerprint` is the alias. Nil, or a blank name, changes
  /// nothing; nil clears the provider.
  public static func setViewNameProvider(_ provider: ((UIView) -> String?)?) {
    HostViewSeams.setNameProvider(provider)
  }

  /// The role of a view class that draws its own text or images; nil leaves
  /// the class as the adapter classifies it. Called once per class, so it
  /// must not depend on an instance. Nil clears it.
  public static func setViewRoleClassifier(_ classifier: ((AnyClass) -> TugboatViewRole?)?) {
    HostViewSeams.setRoleClassifier(classifier)
  }

  /// Turns on React Native identity: taps resolve by walking the native view tree with the shared
  /// React Native path grammar (`docs/design/capture-and-fingerprint.md`, "React Native
  /// canonicalization"): role tokens, `Token#<testID>` or `Token#<ordinal>`, `Window#modal` for a
  /// presented view controller, the route key from `setScreen` (else `rn:root`), and `toolkit:
  /// "react-native"`. `testIdInPath` is `identity.testIdInPath`: off, every `testID` counts as absent
  /// (no segment name, no alias). It replaces the view-name seam for React Native views. Call before
  /// `Tugboat.start`; read for each tap. `nil` turns it off. Any thread.
  public static func setReactNativeIdentity(testIdInPath: Bool?) {
    ReactNativeIdentity.set(testIdInPath.map { ReactNativeIdentity.Settings(testIdInPath: $0) })
  }

  /// Asks the host, once per visible view per capture (main thread), how a
  /// view must be masked; nil from the classifier leaves the view to the
  /// Swift host's own rules. An answer only ever adds coverage: it is applied
  /// after the `markSensitive` check and before the host's own kind rules, and
  /// never un-masks anything. `.wholeFrame` masks the whole screenshot. Nil
  /// clears the classifier. Any thread to set; the classifier itself runs on
  /// the main thread and must be cheap.
  public static func setMaskClassifier(_ classifier: ((UIView) -> TugboatHostMask?)?) {
    HostViewSeams.setMaskClassifier(classifier)
  }

  /// Marks `view` as a list row of data index `index` (nil, or a negative value, clears it): a React
  /// Native path gets one `[item:<index>]` segment in place of the view's own segment, and the
  /// ordinals of everything inside it count from the row. The React Native adapter calls it on the
  /// native view of `Tugboat.ListItem`. Main thread.
  public static func setListItemIndex(_ index: Int?, on view: UIView) {
    HostViewSeams.setListItemIndex(view, index)
  }

  /// Masks `view`'s frame in every screenshot, as `.tugboatSensitive()`
  /// does, without changing identity. Not undone.
  public static func markSensitive(_ view: UIView) {
    HostViewSeams.markSensitive(view)
  }
}
#endif
