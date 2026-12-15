import Foundation
import UIKit

#if canImport(Tugboat)
@_spi(TugboatAdapters) import Tugboat
#endif

/// The Swift side of the React Native module: each method is one call to the
/// same-named `Tugboat` function (as `TugboatModule.kt` on Android). Events
/// are built by the shared engine, never here. Nothing throws or traps into
/// the app; a failure is logged and ignored.
@objc(TugboatRN)
public final class TugboatRN: NSObject {
  // Read on React Native's network queue, written by `start`.
  private static let lock = NSLock()
  private static var capture = false
  private static var allowHosts: Set<String> = []
  private static var errorBodyDenyUrls: [String] = []
  private static var errorBodyUrls: [String]?
  // `networkRoutes` / `networkUnmatchedRoutes` (BLE-671): read for every request.
  private static var routes = ReactNativeRoutes.none
  // The module instance (one per JavaScript context) that last called `start`, until `stop`. A reload
  // creates a new instance and runs `start` again; a repeated `start` in the same context does not restart.
  private static var startedFromJs = false
  private static weak var starter: AnyObject?
  // Calls of Expo's `fetch` that JavaScript began and has not ended (see `beginFetchCall`).
  private static var fetchCalls: [String: TugboatNetworkCall] = [:]
  // Ids of `fetchCalls` in the order they began, so a full map drops its oldest call.
  private static var fetchOrder: [String] = []
  private static let maxOpenFetchCalls = 1024

  /// `config` is what JavaScript passed to `Tugboat.start`; `owner` is the calling module instance.
  @objc public static func start(_ config: NSDictionary, owner: AnyObject) {
    installSeams()
    TugboatAdapters.setHostNamesScreens(true)
    let collector = config["collector"] as? [String: Any]
    // Missing: Tugboat's collector (JavaScript fills it in too). Present but not a URL: refused.
    let baseUrl: URL? =
      (collector?["baseUrl"] as? String).map { URL(string: $0) }
      ?? TugboatConfig.Collector.defaultBaseURL
    guard let collector,
      let baseUrl,
      let apiKey = collector["apiKey"] as? String,
      let app = config["app"] as? [String: Any]
    else {
      NSLog("[TugboatRN] start ignored: collector and app are required")
      return
    }
    let info = Bundle.main.infoDictionary ?? [:]
    func text(_ value: Any?) -> String? {
      (value as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }
    let appInfo = TugboatConfig.App(
      name: text(app["name"]) ?? text(info["CFBundleDisplayName"]) ?? text(info["CFBundleName"]) ?? "",
      version: text(app["version"]) ?? text(info["CFBundleShortVersionString"]) ?? "",
      buildNumber: text(app["buildNumber"]) ?? text(info["CFBundleVersion"]) ?? "",
      appId: text(app["appId"]) ?? Bundle.main.bundleIdentifier ?? "",
      installationId: text(app["installationId"]) ?? "")
    // `identity.testIdInPath` (default on): off, no `testID` enters a path or gives an alias. Read at start.
    let identity = config["identity"] as? [String: Any]
    TugboatAdapters.setReactNativeIdentity(testIdInPath: (identity?["testIdInPath"] as? Bool) ?? true)
    let hosts = (config["networkAllowHosts"] as? [Any])?.compactMap { $0 as? String } ?? []
    // `networkErrorBodyDenyUrls` / `networkErrorBodyUrls` (BLE-623): which URLs may keep an error body.
    // Unset: every body. Read at start and applied to every request from then on, a later `start` with a
    // tightened list included (the session reads them for each request, not when it is made). A value that is
    // not an array of strings keeps no body at all (fail closed), with one warning.
    let urlOptions = TugboatAdapters.errorBodyUrlOptions(
      denyUrls: config["networkErrorBodyDenyUrls"], urls: config["networkErrorBodyUrls"])
    let denyUrls = urlOptions.denyUrls
    let allowUrls = urlOptions.urls
    if urlOptions.malformed {
      NSLog("[TugboatRN] networkErrorBodyDenyUrls and networkErrorBodyUrls must be arrays of strings: no error body is kept.")
    }
    // `networkRoutes` / `networkUnmatchedRoutes` (BLE-671): the route a call is recorded with. Unset: the
    // URL path, as before. A pattern that is refused, or an option of the wrong type, records no unmatched
    // path (fail closed), with one warning.
    let routePatterns = ReactNativeRoutes.from(
      networkRoutes: config["networkRoutes"], networkUnmatchedRoutes: config["networkUnmatchedRoutes"])
    if let warning = routePatterns.warning { NSLog("[TugboatRN] \(warning)") }
    lock.lock()
    capture = (config["captureNetwork"] as? Bool) ?? true
    routes = routePatterns
    allowHosts = Set(hosts.map { $0.lowercased() })
    errorBodyDenyUrls = denyUrls
    errorBodyUrls = allowUrls
    let reloaded = startedFromJs && starter !== owner
    startedFromJs = true
    starter = owner
    if reloaded { fetchCalls.removeAll(); fetchOrder.removeAll() }  // the earlier context's calls never end
    lock.unlock()
    // A reload recreates the JavaScript context and runs `start` again: the session this adapter started
    // ends and a new one begins, and `start` below is then ignored (the configuration is kept, but for `maskLevel`, which the newest start config sets). Called first
    // so a session the earlier start never began (a refused configuration) still starts below. A repeated
    // `start` in the same context is not a reload. A session native code started first is not told apart:
    // brownfield is out of scope.
    if reloaded {
      // The navigation the earlier context reported is stale: the new one reports its own.
      TugboatAdapters.clearHostNavigation()
      // A new JavaScript context: the marks the old one expected are gone.
      ReactNativeMasks.shared.reset()
      // The new session masks at the level of this start config, not the first one's (BLE-781).
      TugboatAdapters.restartWithMaskLevel(maskLevel(config["maskLevel"]))
    }
    // `errorTracking` (BLE-658), checked in JavaScript; absent, error tracking is off and nothing is
    // recorded. `uncaughtExceptions` also turns on the native uncaught exception hook: it records
    // `NSException` crashes, and its disk path keeps a fatal JavaScript error.
    let configured = config["errorTracking"] is [String: Any]
    let errors = ReactNativeErrors.Options(config["errorTracking"])
    ReactNativeErrors.configure(errors, app: appInfo)
    Tugboat.start(
      TugboatConfig(
        collector: .init(baseURL: baseUrl, apiKey: apiKey),
        app: appInfo,
        enabled: (config["enabled"] as? Bool) ?? false,
        maskLevel: maskLevel(config["maskLevel"]),
        captureFocusChanges: (config["captureFocusChanges"] as? Bool) ?? false,
        captureDiagnostics: (config["captureDiagnostics"] as? Bool) ?? false,
        captureResultFrames: (config["captureResultFrames"] as? Bool) ?? false,
        // JavaScript names every screen with setScreen; no view controller is a route.
        trackHostingControllers: false,
        durableOutbox: (config["durableOutbox"] as? Bool) ?? false,
        sdkVersion: text(config["sdkVersion"]),
        // Checked in JavaScript; the host checks the ranges again (one warning) and bounds the ratio.
        capturePixelRatio: CaptureSizingOptions.pixelRatio(config["capturePixelRatio"]),
        captureMaxWidth: CaptureSizingOptions.limit(config["captureMaxWidth"]),
        captureMaxHeight: CaptureSizingOptions.limit(config["captureMaxHeight"]),
        degradedCaptureScale: CaptureSizingOptions.degradedScale(config["degradedCaptureScale"]),
        errorTracking: configured
          ? .init(autocapture: errors.uncaughtExceptions, messages: errors.dropMessages ? .drop : .keep) : nil))
  }

  /// `Tugboat.captureException` and the JavaScript hooks: an error from its parts. Synchronous (on the
  /// JavaScript thread), so a fatal error is on disk before React Native's own handler runs. True when
  /// native took it.
  @objc public static func captureException(_ input: NSDictionary) -> Bool {
    ReactNativeErrors.capture(input)
  }

  @objc public static func activate(_ activationRequestId: String) {
    Tugboat.activate(activationRequestId: activationRequestId)
  }

  @objc public static func deactivate() {
    Tugboat.deactivate()
  }

  @objc public static func stop() {
    lock.lock()
    startedFromJs = false
    starter = nil
    fetchCalls.removeAll()
    fetchOrder.removeAll()
    lock.unlock()
    Tugboat.stop()
  }

  @objc public static func reportNavigation(_ facts: String, seeds: String, focusedRoute: String?, routePaths: String?) {
    TugboatAdapters.reportNavigation(
      factsJSON: facts, seedsJSON: seeds, focusedRoute: focusedRoute, routePathsJSON: routePaths)
  }

  /// The process-wide sink counters as `{pending, accepted, dropped}` numbers. `completion` runs
  /// once, on the main queue.
  @objc public static func health(_ completion: @escaping (NSDictionary) -> Void) {
    Tugboat.health { health in
      completion([
        "pending": NSNumber(value: health.pending),
        "accepted": NSNumber(value: health.accepted),
        "dropped": NSNumber(value: health.dropped),
      ])
    }
  }

  @objc public static func setUserId(_ id: String?) {
    Tugboat.setUserId(id)
  }

  @objc public static func setTraits(_ traits: NSDictionary) {
    var bag: [String: Any] = [:]
    for (key, value) in traits {
      if let key = key as? String { bag[key] = value }
    }
    Tugboat.setTraits(bag)
  }

  /// `<Tugboat.Sensitive>`: the Fabric view calls this on creation (main thread).
  @objc public static func markSensitive(_ view: UIView) {
    TugboatAdapters.markSensitive(view)
  }

  // MARK: Masks

  /// The React Native version (`RCTGetReactNativeVersion()`), set before `start`: the mask rules
  /// mask the React root view whole on a version this SDK is not verified on.
  @objc public static func setReactNativeVersion(_ version: NSDictionary?) {
    ReactNativeMasks.shared.setVersion(version as? [AnyHashable: Any])
  }

  /// `<Tugboat.Sensitive>` with `id` was rendered by JavaScript. Any thread.
  @objc public static func expectMask(_ id: String) {
    ReactNativeMasks.shared.expect(id)
  }

  /// JavaScript no longer renders the mark `id`. Any thread.
  @objc public static func releaseMask(_ id: String) {
    ReactNativeMasks.shared.release(id)
  }

  /// A `TugboatSensitiveView` now carries `id` (its `markId` prop). Main thread.
  @objc public static func markCreated(_ id: String, view: UIView) {
    ReactNativeMasks.shared.created(id, view: view)
  }

  /// The view for `id` was recycled or deallocated. Any thread.
  @objc public static func markDropped(_ id: String) {
    ReactNativeMasks.shared.dropped(id)
  }

  /// `<Tugboat.ListItem index>`: the Fabric view calls this when its `index` prop changes (main
  /// thread). Below 0 clears the hint.
  @objc public static func setListItemIndex(_ index: Int, onView view: UIView) {
    TugboatAdapters.setListItemIndex(index >= 0 ? index : nil, on: view)
  }

  // MARK: Network

  /// True after `start` with `captureNetwork` not false: React Native's HTTP
  /// requests then go through `TugboatHTTPRequestHandler`.
  @objc public static var capturesNetwork: Bool {
    lock.lock()
    defer { lock.unlock() }
    return capture
  }

  /// A session that records each task as `network_call`, with React Native's
  /// own handler as delegate. The route is the `networkRoutes` pattern the URL path matches, else
  /// the URL path (percent-encoded; `networkUnmatchedRoutes: 'drop'` records nothing), never the URL
  /// or query; empty `networkAllowHosts` records every host.
  @objc public static func instrumentedSession(
    configuration: URLSessionConfiguration, delegate: URLSessionDelegate, queue: OperationQueue
  ) -> URLSession {
    // The rules are read for every request, when it finishes (as `networkAllowHosts` is): React Native
    // builds this session once, so rules captured here would keep the first `start`'s.
    return Tugboat.instrumentedSession(
      configuration: configuration, delegate: delegate, delegateQueue: queue,
      errorBodyUrlRules: {
        lock.lock()
        defer { lock.unlock() }
        return (denyUrls: errorBodyDenyUrls, urls: errorBodyUrls)
      }
    ) { request in
      route(of: request)
    }
  }

  /// Expo's `fetch` on iOS (JavaScript wrapper, BLE-745): a call began. `url` is scheme, host and path (JavaScript
  /// strips the query). The route and the host filter are those of `instrumentedSession`, so a `fetch` and an
  /// axios call to one endpoint get one route string. Nothing is recorded when capture is off, the host is not
  /// allowed, or the URL cannot be read. Any thread.
  @objc public static func beginFetchCall(_ id: String, method: String, url: String) {
    guard capturesNetwork, let parsed = URL(string: url) else { return }
    guard let route = route(of: URLRequest(url: parsed)) else { return }
    let call = Tugboat.beginNetworkCall(method: method, route: route)
    lock.lock()
    // A call that never ends (a request with no timeout that never answers) must not grow this without bound.
    while fetchCalls.count >= maxOpenFetchCalls, !fetchOrder.isEmpty {
      fetchCalls.removeValue(forKey: fetchOrder.removeFirst())
    }
    fetchCalls[id] = call
    fetchOrder.append(id)
    lock.unlock()
  }

  /// The call `id` ended: `outcome` is `response` (with `statusCode`), `network_error` or `cancelled`. Any thread.
  @objc public static func endFetchCall(_ id: String, outcome: String, statusCode: Int) {
    lock.lock()
    let call = fetchCalls.removeValue(forKey: id)
    if call != nil, let index = fetchOrder.firstIndex(of: id) { fetchOrder.remove(at: index) }
    lock.unlock()
    guard let call = call else { return }
    switch outcome {
    case "response": call.complete(statusCode: statusCode > 0 ? statusCode : nil)
    case "cancelled": call.fail(.cancelled)
    default: call.fail(.networkError)
    }
  }

  private static func route(of request: URLRequest) -> String? {
    guard let url = request.url else { return nil }
    lock.lock()
    let hosts = allowHosts
    let patterns = routes
    lock.unlock()
    if !hosts.isEmpty, !hosts.contains((url.host ?? "").lowercased()) { return nil }
    let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
    return patterns.route(path.isEmpty ? "/" : path)
  }

  /// `maskLevel` from `start`'s config. Any value but the two narrower level names (absent, another
  /// type, a misspelling, a level this platform does not implement) is `allTextAndMedia`: an unknown
  /// value never selects a narrower level.
  static func maskLevel(_ value: Any?) -> TugboatConfig.MaskLevel {
    switch value as? String {
    case "allText": return .allText
    case "sensitiveInputsOnly": return .sensitiveInputsOnly
    default: return .allTextAndMedia
    }
  }

  // MARK: React Native views

  private static var installed = false

  /// What the Swift host cannot know about React Native's views: its paragraph and image views
  /// draw their own text and pixels, which the screenshot masks. Identity (role tokens, `testID`,
  /// the target rule) is the host's own React Native grammar, turned on in `start`.
  private static func installSeams() {
    lock.lock()
    let first = !installed
    installed = true
    lock.unlock()
    guard first else { return }
    // `<Tugboat.Sensitive>` is transparent to identity in the host's React Native grammar
    // (`ReactNativeViews.isMark`), not here.
    TugboatAdapters.setMaskClassifier { view in
      switch ReactNativeMasks.shared.classify(view) {
      case .text: return .text
      case .media: return .media
      case .wholeView: return .wholeView
      case .wholeFrame: return .wholeFrame
      case nil: return nil
      }
    }
    let paragraph = NSClassFromString("RCTParagraphComponentView")
    let image = NSClassFromString("RCTImageComponentView")
    TugboatAdapters.setViewRoleClassifier { cls in
      if let paragraph = paragraph, cls.isSubclass(of: paragraph) { return .text }
      if let image = image, cls.isSubclass(of: image) { return .image }
      return nil
    }
  }
}
