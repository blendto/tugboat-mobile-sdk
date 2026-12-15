# Tugboat (Swift host)

The version is `TugboatVersion.current` in `TugboatVersion.swift`; the newest
entry here must match it.

## 0.2.0

Released 2026-12-15 (`apple-host-v0.2.0`, main at 9fa25a5), from the mirror
[blendto/tugboat-ios-sdk](https://github.com/blendto/tugboat-ios-sdk) (tag `0.2.0`). It also ships vendored in the React
Native package.

- **Breaking:** the collector base URL is now required, with no built-in default. `Collector.defaultBaseURL` is
  removed and `TugboatConfig.Collector.init(baseURL:apiKey:)` no longer defaults `baseURL`: pass your collector's URL.
  The SDK never sends to an address the app did not give it.
- Error tracking (BLE-653), off by default: do not use it until the collector accepts `error` events.
  `TugboatConfig.errorTracking` is nil by default: nothing is recorded until it is set (`ErrorTracking()`).
  `Tugboat.captureException(_:properties:)` records a handled `Error` or `NSException` as an `error` event
  (`evidence.error`: mechanism `manual`, causes from `NSUnderlyingErrorKey`, the raw `callStackSymbols`, the main
  executable's `LC_UUID` as `buildId`). `TugboatConfig.errorTracking` (`ErrorTracking(autocapture:messages:buildId:)`; `buildId` overrides the
  `LC_UUID`):
  `autocapture` chains `NSSetUncaughtExceptionHandler` and records an uncaught exception as `fatal` (mechanism
  `nsexception`), written to disk before the handler installed earlier runs and sent on a later launch (the dying process never
  sends the batch that holds it, so it is not sent twice); `messages:
  .drop` sends no exception messages. A contract change in captured evidence when used. New API.
  For the React Native adapter (BLE-658), SPI (`@_spi(TugboatAdapters)`): `TugboatAdapters.captureException`
  records an error from its parts (type, message, raw stack per exception; mechanism, handled, fatal, build id), a
  fatal one on the uncaught exception path (on disk, then the outbox); `setUncaughtExceptionFilter` passes an
  uncaught `NSException` on unrecorded (React Native's `RCTFatalException` for a JavaScript error it already
  recorded).
- A tap that opens a screen hosting a new nested navigator records one `route_change` (BLE-934). The nested
  `.tugboatNavigator`'s first push (a `NavigationStack` inside a presented screen or a tab shown for the first time)
  arrives while the change that showed its host `.tugboatScreen` still waits for its route capture, so the session
  engine folds it in: that change is named by the first screen (`route`, `navigatorId`, `routeInstanceId`,
  `routeStack`) and keeps its cause. Before, the first screen was a separate `route_push` with `causeOutcome:
  none`. A first screen that comes after the change was recorded is still a `route_push`. A contract change in
  captured evidence. No API change.
- A tap is linked to a screen change on a parent navigator (BLE-929, BLE-930). A `.tugboatNavigator` sends the
  `.tugboatScreen` around it as its host route on every fact and seed, and the session engine claims a tap for a
  change on the navigator it landed in or any ancestor: a tap in a tab's `NavigationStack` that presents a screen on
  the root, or switches tabs, now has the tap as `causeEventId`. A `TabView` switch changes no stack, so the shown
  tab's navigator is seeded again, silently (no `route_change`): a tap in it then refuses a change in the tab shown
  before. A contract change in captured evidence. No API change.
- A session start records one `session_start`, however many navigators are on screen (BLE-928). Every seed but
  the one the visible chain ends on (the root under a `.tugboatNavigator`, say) is sent `silent`: the engine
  registers its stack with no `route_change`. Before, each navigator with a stack recorded its own `session_start`.
  A nested navigator's first screen shown later is still a `route_push`: it names a screen its host route does not.
  A contract change in captured evidence. No API change.
- A launch records one `session_start` too (BLE-928). A session started before any screen (`didFinishLaunching`) seeded
  nothing, so each navigator's first screen was a `route_push`. The first screens are now held to the first frame
  that shows them and sent as seeds, all silent but the deepest, which records the `session_start` and asks for a
  frame of its own. If nothing can be seeded (a navigator whose host was never seen), the held changes go out as
  they were.
- Every `route_change` of a live navigation carries `causeOutcome` and the session schema is `11` (BLE-927, from the
  session engine).

## 0.1.5

Released 2026-12-11 (`apple-host-v0.1.5`, main at 0910b57), from the mirror
[blendto/tugboat-ios-sdk](https://github.com/blendto/tugboat-ios-sdk) (tag `0.1.5`). It also ships vendored in the React
Native package.

- The first tap after a rotation or a window resize (split view, Stage Manager) has a `position` (BLE-625). The
  session engine now takes a forced capture as soon as the capture boundary changes, so the tap has a before-frame
  of the new boundary; before, it had no `beforeFrame` and no `position` until another capture landed. One extra
  frame (trigger `manual`) per boundary change, in the foreground only. No API change.
- `TugboatConfig.capturePixelRatio` (default `0.75`, unchanged), `captureMaxWidth`, `captureMaxHeight` (default `nil`)
  and `degradedCaptureScale` (default `0.8`), with Flutter's `TugboatReplayConfig` names and meaning: JPEG pixels per
  point of a replay frame, lowered so the key window (its bounds when the capture is requested) fits the width and
  height limits, then times `degradedCaptureScale` while the screenshot budget is exceeded. The ratio is never above
  the screen's scale (no upscaling; bounded before the degraded scale) and at most 4.0. A non-finite, zero or negative
  ratio, a non-positive limit or a scale outside (0, 1] is the default, with a warning when a session starts. Mask rectangles and
  pointer facts are in points and do not depend on it. The defaults capture exactly as 0.1.4.
  Flutter has no upper bound and checks the values only in debug builds; the defaults are the same.
- `engine.configure` now always states `capture.degradedScale` (0.8 by default, the engine's own default).
- The new `init` parameters are last and defaulted, so existing calls compile unchanged.

## 0.1.4

Released 2026-12-08 (`apple-host-v0.1.4`, main at f9d8415). The first release for Swift Package Manager, from the mirror
[blendto/tugboat-ios-sdk](https://github.com/blendto/tugboat-ios-sdk) (tag `0.1.4`). Not on CocoaPods trunk (read-only from
2 December 2026): 0.1.3 stays the last pod, and `Tugboat.podspec` stays at 0.1.3. It also ships vendored in the React
Native package.

- `TugboatConfig.Collector(apiKey:)` delivers to Tugboat's collector, `Collector.defaultBaseURL`
  (`https://collector.gettugboat.com`), as Flutter does: `baseURL` now defaults to it.
- `TugboatConfig.MaskLevel` has two more cases, `.allText` and `.sensitiveInputsOnly` (BLE-781). `.allText` masks
  text (UIKit text views, editable fields, allowlisted SwiftUI text layers) and not images; `.sensitiveInputsOnly`
  masks only secure inputs (`isSecureTextEntry`, an email or phone `keyboardType`, an email, phone or password
  `textContentType`). At every level these stay masked: web views, representables, renderers, layers with
  content the allowlist does not know, `.tugboatSensitive` marks, and every whole-frame fallback. The default
  stays `.allTextAndMedia`, so a `switch` over `MaskLevel` in app code needs the new cases.
- `TugboatAdapters.restartWithMaskLevel(_:)` (SPI, for the React Native adapter): `restart()` that also makes the
  stored configuration's `maskLevel` the given one, so after a reload the level of the newest `Tugboat.start`
  applies, narrower or wider (a second `start` is ignored). The level change and the restart run in one
  main-thread turn; while dormant nothing restarts and the level applies to the next session.

- The fingerprint schema is now `8` (BLE-757), read from the engine as before
  (`tb_session_engine_fingerprint_schema_version()`). The React Native path grammar ships under schema 8;
  UIKit and SwiftUI paths and hashes are unchanged, but anchors and the collector record carry
  `fingerprintSchemaVersion` 8, so Atlas corpora from this release are keyed under 8.
- Stopping the SDK makes one last, immediate attempt at a `session_end` that only a lifecycle `Retry-After`
  wait was holding back (BLE-754), as Flutter 0.12.16 does. `stop()` already waits up to 25 seconds for the
  `session_end` to settle, so the attempt matters when the wait outlasts that (repeated 429 or 503 answers) or
  when the host disables itself after internal errors; before, that post was never sent. The attempt ignores
  the wait, is not retried, does not block the stop, and its answer is not used. The request keeps running
  after `stop()` returns and the host is released (the HTTP executor stays alive until it completes or its
  deadline passes). Other queued events and frames are still dropped. Needs the engine's `engine.dispose`
  rule (engine 0.1.2). No API change.
- `Tugboat.instrumentedSession` and `Tugboat.data(for:session:delegate:route:)` accept `errorBodyDenyUrls`
  and `errorBodyUrls` (BLE-623): which request URLs may keep an error body, with `tugboat_dio`'s rules (the
  engine applies them: `host[/path]` globs, deny wins, an allow list must allow every redirect hop). Defaults
  keep every error body; existing calls compile unchanged. `instrumentedSession` reads each task's
  redirect hops from its metrics; `data(for:)` sees the request URL, the final URL, and the hops its metrics
  report. The host is `URL.host`, so an internationalized name is its punycode form (an ASCII pattern can
  name it); the path is sent raw and the engine normalises it as Flutter does.
- `Tugboat.instrumentedSession(configuration:delegate:delegateQueue:errorBodyUrlRules:routeResolver:)`: the
  rules are a function read for every task when it finishes, for a host that changes them after the session
  exists (React Native).
- `TugboatAdapters.errorBodyUrlOptions(denyUrls:urls:)` (`@_spi(TugboatAdapters)`): the lists from untyped
  option values; a value that is not an array of strings keeps no error body (fails closed).
- `TugboatAdapters.beginNetworkCall(method:route:errorBodyDenyUrls:errorBodyUrls:)` and
  `TugboatAdapters.complete(_:statusCode:attemptCount:errorResponseBody:requestUrls:)` (new
  `@_spi(TugboatAdapters)` API): the same for an HTTP-client adapter (`TugboatAlamofire`).
- `Tugboat.health(completion:)` and `await Tugboat.health()` (new public API, no change for apps that do not
  call it) return `TugboatSinkHealth`: the `pending`, `accepted` and `dropped` counts of the collector sink,
  with the fields and meaning of Flutter's `TugboatSinkHealth`. The totals are for the whole process, so
  they survive a session ending and a new activation or `restart()`, and a session still delivering its
  last events after `stop()` is counted until its engine is gone. `completion` runs once, on the main queue,
  in any state (zero before the first session). Nothing is sent to the collector. BLE-678.
- `TugboatAdapters.reportNavigation(factsJSON:seedsJSON:focusedRoute:routePathsJSON:)` (new
  `@_spi(TugboatAdapters)` overload, no change for apps that do not call it): a host marks each screen
  container with its route key (React Native: the `nativeID` `tugboat-route:<route key>`, from
  `Tugboat.screenLayout`), and a tap is rooted at the route of the nearest marker above the hit view,
  else at the focused route. A tab bar or a JS header, which sits outside the focused leaf screen, keeps
  the route that encloses it, so one control has one fingerprint on every tab. The marker is no path segment
  and no kept view, but it scopes the unnamed ordinals: what is inside a screen does not count toward the
  ordinals of views outside it. BLE-738.

- Interactions right after a navigation keep their position (BLE-743): a tap, swipe or scroll inside the
  route-settle window now has `payload.position` (and `endPosition`, `delta`) from the capture boundary, with
  no `beforeFrame`. Comes from the engine (engine 0.1.2, compiled from this repository); no Swift API change.
- `TugboatConfig.captureResultFrames` (default `false`) sets the engine's `interaction.resultFrames` (BLE-782;
  Flutter's `captureResultFrames`): a network call a tap caused waits for one frame with trigger `result`, and
  carries `relatedEventId` and `afterFrame`. Contract change only when turned on (a new frame trigger value, new
  `network_call` envelope fields); the collector must accept them first. With it off the `engine.configure` input
  is unchanged.

## 0.1.3

The final CocoaPods trunk release of `Tugboat` (it includes the 0.1.2 changes below; 0.1.2 was never
published). CocoaPods trunk turns read-only on 2 December 2026. It pins `TugboatSessionEngine` 0.1.1,
the last trunk release of the engine pod. React Native uses the copy vendored in its npm package.

- `TugboatAdapters.setMaskClassifier(_:)` and `TugboatHostMask` (new `@_spi(TugboatAdapters)` API): a host
  framework adapter (React Native) tells the screenshot mask walk how to mask a view it owns, once per
  visible view per capture on the main thread. `.text` and `.media` mask the view's frame, `.wholeView`
  masks its whole bounds as a box (nothing below it is walked; the frame's coverage reports
  `walkExhausted`, and `wholeFrame` when the box covers nearly the whole window), and `.wholeFrame` masks
  the whole frame, reported as `walkExhausted`. An answer only adds coverage and never removes a mask the host adds itself;
  nil from the classifier leaves the view to the host's rules. No change for an app that does not set it.
- `markSensitive(_:)` now masks the frame of every visible view below the marked view too, not only the
  marked view's frame: a React Native view does not clip, so a child can be drawn outside its parent. No
  change for an app that does not call it.
- `TugboatAdapters.setListItemIndex(_:on:)` (for the React Native adapter): a view carrying a list
  row's data index is one `[item:N]` segment of a React Native path, in place of its own segment, so
  the same row has the same path before and after a scroll. Ordinals inside the row count from the
  row; the row is not counted in its siblings' ordinals; a row wrapper is never a tap target, and a target inside a hinted row has `medium` confidence. BLE-729.

## 0.1.2

Never published on its own: folded into 0.1.3, the final CocoaPods trunk release.

- `TugboatAdapters.reportNavigation(factsJSON:seedsJSON:focusedRoute:)` and `clearHostNavigation()`
  (`@_spi(TugboatAdapters)`, for the React Native adapter): a host that names its own routes sends
  the engine's `navigation` facts, the `session_start` seeds of every navigator and the route path
  every tap anchor is rooted at. The seeds are kept and replayed at every session start. With
  `setHostNamesScreens(true)` a tap's route key is the host's route, else `rn:root` (low
  confidence). BLE-687.
- Session engine: a route removal that reveals no new route (the departing route is not the visible
  one, or a route the engine never saw) still drops the routes it names from the navigator's stack,
  with no `route_change`. Before, the next push reported a stale `routeStack` and `stackRevision`,
  and an unknown departing route removed the visible one. BLE-739.

- `TugboatAdapters.setReactNativeIdentity(testIdInPath:)` (new SPI for the React Native adapter; no change
  for apps that do not call it). With it on, a tap resolves from the native view tree under the React
  Native root with the shared path grammar (`docs/design/capture-and-fingerprint.md`, "React Native
  canonicalization"): role tokens (`Pressable`, `View`, `Text`, `Image`, `Scrollable`, `TextInput`,
  `Switch`, `Node`), `testID` names with the usable-`testID` floor, transparent UIKit internals,
  `Window#modal` for presented controllers and other windows, `toolkit: "react-native"`. A tap with no
  target is `no_actionable_candidate`. A scroll anchor is the scroll view's own component, not a
  `Pressable` above it. Inside a hosting view (native chrome under the tree; on iOS 27 a navigation bar is one
  hosting view for all its buttons) a tap resolves to the `UIControl` under the finger,
  `Host#<k>/Control#<n>` (ordinal among the host's controls), role `button` for button classes, actions
  `tap`: the back button and a right bar button get different fingerprints. A tap in a hosting view
  with no control under it (SwiftUI text, empty space, a SwiftUI `Button`, the navigation bar title) has no
  target (`no_actionable_candidate`). A React Native view inside a hosting view (a custom bar item such as
  `headerRight`) follows the React Native rules and takes priority over the control rule
  (`Host#0/Pressable#save`). A scroll anchor under a hosting view is unchanged (the rule applies to taps
  only). A contract change in captured evidence for React Native apps
  on iOS only; native SwiftUI apps are unchanged.

## 0.1.1

- `Tugboat.restart()` (new public API): ends the running session (`session_end`) and starts a new one on
  the same configuration with a fresh `idSeed`, so a new session id and `sessionEpoch`. The activation
  request, user id and traits carry over; the state goes `active` to `starting`, never `stopping`. It does
  nothing while dormant. The React Native adapter calls it when a JavaScript reload runs `start` again.
- The host runs the engine's settled re-sample (BLE-674) for a host with a scene inventory source. After
  each captured frame it sends the source's inventory (`scene.inventory`, labelled with the capture's
  moment: `initial`, `resume`, `route`, `tap`, `gesture`, `scroll`), as Android does; the engine arms its
  watch on the first. While the watch is armed it ticks a `CADisplayLink` at about 10 per second and
  reports `scene.frame` (at most one per 80 ms) only when the source's `drawToken` changed, so an idle
  screen posts nothing; disarmed, the link is stopped. It executes `scene.sample` and sends the source's
  inventory back as `scene.inventory {resample: true}`. `capabilities.nativeSceneInventory` and
  `capabilities.resampleSettledInventory` are sent together when a source is installed; the engine arms
  the watch only with both. Apps are unchanged: no source exists yet (building an inventory from SwiftUI
  and UIKit is milestone 7).
- `@_spi(TugboatAdapters)` (not public API), for the React Native adapter: `SceneInventorySource`
  (`sampleInventory(for:)` for a captured frame or a re-sample, and a required `drawToken`);
  `TugboatAdapters.setSceneInventorySource(_:)` installs or removes it, for the next session (install it
  before `Tugboat.start`, or call `Tugboat.restart()`); `TugboatAdapters.sendSceneInventory(_:resample:)`
  posts an inventory to the running session from any thread, for a source whose inventory comes from
  JavaScript and so cannot be returned on the main thread: it returns nil from `sampleInventory(for:)` and
  posts the first inventory, and the answer to a sample, later. `api-tugboat.txt` now pins SPI protocols
  and their requirements.

## 0.1.0

Published on CocoaPods trunk as `Tugboat`. The native SwiftUI SDK: public facade, engine wiring, capture,
the SwiftUI adapter, and a sample app (`platforms/apple/Samples/TugboatSwiftUISample`).

- `TugboatConfig.sdkVersion` (optional): the `X-Sdk-Version` of every collector
  request, for a wrapper that reports its own package version, as Flutter does.
  Nil, blank or with control characters keeps this library's version.

- Event shape on iOS, as Flutter and the Android SDK: starting while the app is
  active reports `resumed` once, so a launch records `app_foregrounded` (a start
  before the app is active gets it from `didBecomeActive`; like every `resumed`
  it requests a forced `lifecycle` capture, which a queued `initial` capture
  absorbs: the sample's launch still uploads an `initial` and a `route` frame); an HTTP error
  response that carried no bytes records an empty text `errorResponseBody` through
  the instrumented session and `Tugboat.data(for:)` (an empty JSON body gives
  none; the Alamofire monitor sees no data for it and records none), as `tugboat-okhttp` and Dio; a named view's
  anchor carries `actions: ["tap"]` and `enabled` (the view takes touches and is
  not marked not-enabled).

- A pop back to a screen several levels down (a screen that appears while
  already below the top, as with React Native `popTo`) is one `pop` fact that
  names the screens in between (`skippedInstanceIds`, engine change
  BLE-709), as on Android and Flutter. `routeStack` is the remaining screens,
  `fromRoute` the screen that was on top, and the causing tap is kept. Before,
  the in-between screens stayed in `routeStack`. A contract change.

- Seams for the React Native SDK (no change for apps that do not use them;
  `@_spi(TugboatAdapters)`, not public API): `TugboatAdapters.setScreen(name:instanceId:)`
  names the current screen without `.tugboatScreen` (a push, or a pop to an
  instance id already on the stack, plus the route key);
  `setViewNameProvider` gives plain UIKit views a name (a `testID`): a named
  view is a tap target and a `Named#<ordinal>` path segment, and its name is
  the anchor's tag and alias; `setViewRoleClassifier` says which view classes
  draw their own text or images, which the screenshot then masks whole;
  `markSensitive(_:)` masks a view and its subtree like `.tugboatSensitive()`
  without changing identity; `setHostNamesScreens(true)` makes the first screen
  named in a session its initial route (`session_start` with `captureFrame`, as
  Flutter, a frame of its own) instead of a push. Off by default.

- SwiftUI masks on iOS 27 (BLE-702): the layer allowlist and the SwiftUI
  platform-view hosts are verified for iOS 27 (same class names as iOS 26;
  probed on the iOS 27.2 simulator, 2026-11-28; the iOS 27.0.1 device run is
  pending). Before, every window with a SwiftUI hosting view (for example a
  React Native native-stack header) was masked whole on iOS 27
  (`unverifiedLayerAllowlist`). An iOS major without an entry still masks such
  a window whole.

- Fingerprint schema 7 and alias confidence (contract change: identity,
  BLE-670): anchors carry `schemaVersion` 7, read from the engine
  (`tb_session_engine_fingerprint_schema_version()`), as Flutter 0.11.0+. The
  hash is unchanged; schema 7's Flutter canonical-tree rules do not apply to a
  SwiftUI path. A tag no longer raises confidence: the path is `medium` in a
  list cell and `low` otherwise (a tag made it `high`), as Flutter 0.12.x. A
  target anchor is never `high`. The collector `session_start` `appInfo`
  carries `installationId` and frame uploads carry `frameMetadata.triggeredAt`
  (Flutter 0.11.5 and 0.12.3).

- Session and event ids, installation id (contract change: identity, BLE-618):
  session ids are `session-<UUIDv4>` and event ids `event-<UUIDv4>` (were
  `session-<epoch microseconds>` and `event-<counter>`), as Flutter 0.12.3;
  the host sends the engine 32 fresh random bytes (`session.start.idSeed`)
  per session. `TugboatConfig.App.installationId` is now optional: when blank
  the SDK mints a random UUID on first launch (seeded with
  `identifierForVendor`), keeps it in `tugboat/installation_id` under the
  Application Support directory, and sends it as `appInfo.installationId`,
  as Flutter 0.11.5. The file is read or written on the engine queue, before
  `session.start`, never on the main thread. A non-blank host id wins.
  `TUGBOAT_LAUNCH` / `TUGBOAT_HEALTH` print the new `session-<UUIDv4>` id.
- Delivery under stalled uploads (contract change: sink behaviour; matches
  Flutter 0.11.1 and 0.11.2, engine rules in `core/session-engine`):
  frames wait under 400 frames and 8 MiB and evict unreferenced frames
  first; a pass uploads frames between event batches and drains only the
  events queued when it began; a hung or failing events endpoint holds fresh
  events in retry batches unsent; a rejected lifecycle post other than
  `session_start` is dropped; `collector_request` and `collector_flush`
  diagnostics and the final frame drop count are recorded; lifecycle `atMs`
  stays on the monotonic clock. The engine reports the sink's real `pending`,
  `accepted` and `dropped` (`engine.health`), SDK-local, never sent to the
  collector.
- Background flush (contract change: delivery): with `durableOutbox` on,
  entering the background runs `transport.flush` under a `UIApplication`
  background task that ends once the flush's outbox writes land, or at
  expiration. Nothing is begun in an app extension.
- Privacy manifest: `PrivacyInfo.xcprivacy` declares system boot time
  (`35F9.1`) and file timestamp (`C617.1`) API use, no tracking, and the
  collected data types (see README, "Privacy manifest").
- The outbox forgets a key's attempt number once its last request is
  answered, so its in-memory tracking no longer grows with every key sent.

- Frame backend name (contract change: `frameMetadata` values):
  `requestedBackend` and `resolvedBackend` are `iosViewHierarchy`, no
  longer `nativeCpuExperimental`. Needs a collector that accepts the native
  backend names (pmkit-collector#38); an older one rejects every frame
  upload with 400.
- Public API: `Tugboat.start(TugboatConfig)`, `activate(activationRequestId:)`,
  `deactivate()`, `setUserId`, `setTraits`, `stop`; `lifecycleState`,
  `isActivated`, `activationRequestId`; `TugboatConfig` (`Collector`, `App`,
  `enabled`, `MaskLevel`, `captureFocusChanges`, `captureDiagnostics`,
  `trackHostingControllers`, `swiftUIAccessibilityIdentity`,
  `explorationRunId`); `TugboatLifecycleState`;
  the `.tugboatTag(_:accessibility:)`, `.tugboatSensitive()`,
  `.tugboatScreen(_:presentation:)` and `.tugboatNavigator(_:)` view
  modifiers. Idempotent start; nothing throws or traps into the app.
- Activation matches Flutter's `TugboatReplay` (contract change, D1):
  `TugboatConfig.enabled` defaults to `false`, so `start` stores the
  configuration and stays dormant (no engine, observers, method exchange,
  threads, or network) until `activate(activationRequestId:)`; `enabled: true`
  starts a session at `start` with no activation id. `activate` puts the id
  on `session.start` (blank is omitted; Flutter sends `""`), is a no-op for
  the same id, and for a new id ends the session and starts another with a
  new `sessionEpoch` (`active → starting`, never `stopping`); one made before
  `start` is applied by `start`. `deactivate()` fences coded events and
  network calls on the calling thread, ends the session (`session_end`), and
  keeps an `enabled: true` configuration down until the next `activate`.
  `stop()` also forgets the activation request and that override; it is not
  Flutter's `disabled`. With launch inputs, `TUGBOAT_LAUNCH` is logged at
  `start` whatever the lifecycle and `TUGBOAT_HEALTH` ten seconds later, each
  with the running session's `captureSessionId` (none while no session runs);
  HEALTH reports the lifecycle state name and `activationRequestId` and is
  cancelled only by `stop()`. User id, traits, and event hooks are kept
  across dormant periods. The hosting-controller method exchange is
  installed at the first session start, never while dormant, adopts the
  hosting controllers already on screen for the `session_start` seed, and
  stays installed (inert) after `deactivate` or `stop`. While no session
  records, `.tugboatScreen` callbacks keep only the current navigator stacks
  (no unbounded queue).
- `locale.set` on `NSLocale.currentLocaleDidChangeNotification` (same object
  as `session.start.locale`, deduped, observed only while a session runs);
  `TugboatConfig.captureDiagnostics` (engine capability
  `captureDiagnostics`, default off); `TugboatConfig.explorationRunId` on
  `session.start` when non-blank (Flutter sends a blank one verbatim).
- `.tugboatSensitive()`: the view's frame is masked in every mask mode,
  including the verified layer-allowlist path where plain colour fills stay
  visible. The mask walk masks the marker's host by kind
  (`ViewKind.sensitiveMarker`); identity skips it, so taps, paths, and
  fingerprints are unchanged.
- Coded events and network calls, the Flutter evidence API:
  `Tugboat.eventHook(source:parameterPolicy:)` → `TugboatEventHook.record(_:parameters:)`
  (`external_event`), with `TugboatParameterPolicy` `.allowAll` (default),
  `.namesOnly`, `.allowList`, `.transform` and the `.drop` sentinel; and
  `Tugboat.beginNetworkCall(method:route:)` → `TugboatNetworkCall`
  `complete(statusCode:attemptCount:errorResponseBody:)` /
  `fail(_:statusCode:attemptCount:errorResponseBody:)` with
  `TugboatNetworkFailure` `.networkError` / `.cancelled` (`network_call`).
  Callable from any thread; the time is taken on the calling thread. A
  token counts only its first `complete` or `fail`; a nil or empty route,
  or a call while not started, stopped or disabled, records nothing. The
  session engine applies the policy, limits and error-body rule
  (`evidence.externalEvent`, `evidence.networkCall`); the SDK runs a
  `transform`, sorts keys, and encodes values. The sample records one
  event and one call.
- Automatic network calls, opt-in and without `URLProtocol` or swizzling:
  `Tugboat.instrumentedSession(configuration:delegate:delegateQueue:routeResolver:)`
  returns a `URLSession` whose delegate forwards every callback the app's
  delegate implements, unchanged, and records one `network_call` per task.
  Timing comes from the task's metrics; `URLError.cancelled` is
  `cancelled`, other errors are `network_error`. For status 400 or more,
  delegate-based data tasks keep at most 65,537 bytes of the body they
  already deliver, sent as JSON text (complete, and `application/json`,
  `text/json` or `+json`) or as text cut
  within 4100 bytes (evidence-messages.md section 4.5). Completion-handler,
  `async`, and download tasks record no body. `Tugboat.data(for:session:delegate:route:)`
  records an `async` call with its error body on any session, including
  `URLSession.shared`. `TugboatRouteResolver` is
  `(URLRequest) throws -> String?`; its result is trimmed as Dart trims, and
  nil, empty, or a throw records nothing. `URLSession.shared` and other
  sessions are not observed. Query strings, headers, request bodies, and
  error text are never read. The manual API is unchanged. Internally,
  `EvidenceEncoder` sends a byte-read JSON body as `{"jsonText": …}`, and
  `@_spi(TugboatAdapters)` adds what the separate `TugboatAlamofire`
  package needs.
- Nested navigators and presentation kinds, set by the app (nothing is
  read from UIKit yet): `.tugboatScreen(_:presentation:)` takes
  `TugboatScreenPresentation` `.automatic` (default, `page` for now),
  `.page`, `.sheet`, `.dialog` or `.popup` as the route's `overlayKind`;
  `.tugboatScreen("X")` still compiles and its facts are unchanged. A
  sheet's screen without its own stack is a route on the presenting
  navigator, so the engine records `presentedOver*`, and its dismissal is
  the existing `pop`; a sheet with its own stack puts its root screen
  inside its `.tugboatNavigator`.
  `.tugboatNavigator(name)` puts the screens inside it on navigator
  `swiftui-screens/<name>`, with `parentNavigatorId` the enclosing
  navigator on transitions and `session_start`; the root navigator stays
  `swiftui-screens` with no parent. A nested navigator is forgotten when
  its host screen leaves, and a stacked sheet's navigator when the sheet is
  dismissed from any depth. Tab switches send nothing (the hidden tab
  keeps its stack; route keys follow the shown tab). The first navigation
  after a tab return or a stacked sheet's dismissal is not attributed to
  its tap (no cause, no afterFrame). A navigator forgotten and used again
  in a session gets an engine id not yet issued in that session
  (`<name>`, `<name>#2`, …; navigators live at `start()` keep theirs), so
  a reopened stacked sheet starts a fresh engine stack. Sibling navigators are treated as
  mutually exclusive, like tabs: not for any `NavigationSplitView` column
  or panes shown together (a collapsed split's back sends nothing and the
  detail stack grows; detail-only opt-in reports each back as a root
  `push`), and every tab needs its own navigator with a screen (otherwise
  a hidden tab is torn down and its next back is a `push`). `session_start` seeds every navigator with a
  non-empty stack, the visible chain last, and route keys follow the
  visible chain's top. Contract change for apps that opt in: a sheet's
  route identity moves from `page` to `sheet`. Hosting-controller routes
  stay `page`.
- `.tugboatTag(_:accessibility:)`: `accessibility: true` (default false)
  also sets the tag as the content's `accessibilityIdentifier`, for UI tests
  and exploration runs; the marker stays hidden from accessibility and
  identity is unchanged. `.tugboatTag("x")` still compiles. Measured by the
  sample's XCUITests (`TugboatSwiftUISampleUITests`, CI job `sample-ui`).
- `TugboatConfig.swiftUIAccessibilityIdentity` (ADR 0010): opt-in identity
  for untagged SwiftUI taps from the in-process accessibility tree, `.off`
  by default, `.sampled(rate:)` drawn once per process launch, or `.on`.
  Only on iOS 18 (elsewhere as `.off`). Taps that would be
  `no_actionable_candidate`, or resolve to a list cell or scroll view, get
  an `AXIdentified#<k>` or `AX<Role>#<k>` path segment; the identifier's
  value, labels and values are never sent. The tree is built once per
  process on the main queue's next turn after the first such tap, and its
  measured scroll, CPU and memory cost lasts for the process (see the
  README). Tagged and UIKit taps are unchanged.
- Engine wiring: `engine.configure` with every `session_start` field the
  collector requires (start is refused and logged when one is missing),
  `limits`, the SwiftUI `gesture`, `capture.answerTimeoutMs` 5000,
  `collector.enabled`, `focusChanges`, `captureDiagnostics`; `session.start`;
  application notifications to `app.lifecycle`; `identity.set` /
  `traits.set`; adapter facts (navigation included) as per-frame batches.
- `stop()`: `session.end`, then `engine.dispose` and handle destruction once
  the `session_end` post settled (bounded at 25 s on a background thread;
  immediate when none will be posted). Nothing is kept alive when the post
  never settles.
- Capture: `capture.request` drawn by `TugboatCaptureRuntime` 0.2.0
  (`viewHierarchy`, the key window). Masks, structure signature, boundary,
  `surface`, and pixel size come from one reading in the same main-thread
  turn as each draw; every request answered once by id, in any order
  (C16); every runtime status mapped explicitly; `frameMetadata` backends
  `iosViewHierarchy`; `frame.maskCoverage` on every captured frame;
  `surface` on window size changes (key-value observation).

- SwiftUI adapter (internal): `input.pointer` (window points, unique contact
  ids, tap evidence at the down position), `scroll`, `navigation`, and
  `focus` facts, batched once per frame; SwiftUI identity (`.tugboatTag`
  frames, UIKit roles, list index paths, `.tugboatScreen` route keys,
  `toolkit: "swiftui"`); mask rectangles for `allTextAndMedia` from UIKit
  views and a per-iOS-major SwiftUI layer allowlist (iOS 26), fail-closed
  elsewhere (unverified majors, animations, opaque renderers, app
  representables), with a per-frame `MaskCoverage` summary.

- `EngineBridge`: calls the session engine's C ABI directly through the
  `TugboatSessionEngine` SwiftPM target and copies each engine-owned
  response into `Data`.
- Engine host: one handle driven from one serial `tugboat.engine` queue.
  Facts are posted with their own `at`. A non-`ok` status drops the message
  and releases its frame handles. Three `internal_error`s in a row shut the
  host down. Shutdown first submits `engine.dispose` (the engine reports
  undelivered work), honouring its `frame.release` but starting no new IO
  or timers.
- Effect executors:
  - `timer.schedule` / `timer.cancel` (`DispatchSourceTimer` on the uptime
    clock, saturating deadlines);
  - `http.send` (ephemeral `URLSession`, the Flutter collector headers and
    multipart layout, `timeoutMs` as a total deadline, no redirects, a
    response body of at most 64 KiB cut at a UTF-8 boundary, and statuses
    outside 100–599 reported as `error`);
  - `frame.release` (frame handle table).
- Durable outbox, opt-in (`TugboatConfig.durableOutbox`, default `false`;
  `outboxMaxBytes`, `outboxMaxEntries`, `outboxMaxAgeMs`,
  `outboxMaxAttempts`): requests the collector has not accepted are kept in
  `Application Support/Tugboat/outbox/v1/` (excluded from backup,
  `completeUntilFirstUserAuthentication`) under keys derived from their
  bodies, written alongside the send, deleted on a 202 or a non-retried
  status (a late answer for an earlier attempt never deletes), and
  replayed one at a time, oldest first, with backoff and `Retry-After`,
  only while a later session runs; `outboxMaxAttempts` counts replays, not
  engine retries. Every `start` with the outbox on (dormant included) runs
  a disk-only sweep for the age and size bounds. Unreadable files are
  skipped, never deleted. Keyed requests carry
  `Tugboat-Delivery-Key`. Entries hold no API key (a salted HMAC of base
  URL, app id and key; a mismatch deletes unsent). New
  `Tugboat.clearPendingData()`; a `start` with `durableOutbox` false also
  wipes, a dormant start keeps; sessions started before a wipe write
  nothing more. With the outbox on, `paused` also posts
  `transport.flush`. Contract change: delivery (sink behaviour).
- `HTTPExecutor` forwards a trimmed `Retry-After` on `transport.result` (at most
  128 bytes); a longer value is dropped so the engine never rejects an
  otherwise valid answer.
- Device Farm exploration tooling: when `TUGBOAT_EMIT_SCENE_INVENTORY` /
  `TUGBOAT_ACCEPT_ACTION_CONTEXT` (environment or `--tugboat-*` launch args)
  request capture, log `TUGBOAT_LAUNCH` and `TUGBOAT_HEALTH` once per process
  via `os_log` (subsystem `com.gettugboat.sdk`, category `launch`). iOS device
  logs are not consumed by exploration tooling today; parity is for operators
  and future scraping. Collector URL override not applied in v1.
