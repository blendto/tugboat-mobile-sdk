# tugboat-android

## 0.2.0

Released 2026-12-15 on Maven Central (`tugboat-android-v0.2.0`, main at 9fa25a5).

- **Breaking:** the collector base URL is now required, with no built-in default. `CollectorConfig(apiKey)` and
  `CollectorConfig.DEFAULT_BASE_URL` are removed: pass your collector's URL, `CollectorConfig(baseUrl, apiKey)`. The
  SDK never sends to an address the app did not give it.
- Error tracking (BLE-653), off until you opt in: the collector does not accept `error` events yet and rejects the
  whole batch that holds one, so do not use it before the collector release that does.
  `TugboatConfig.errorTracking` is null by default: nothing is recorded until it is set (`ErrorTracking()`).
  `Tugboat.captureException(throwable, properties)` records a handled exception as an `error` event (`level: error`,
  mechanism `manual`) with its cause chain, each exception's frames as a raw stack, and its message.
  `TugboatConfig.errorTracking = ErrorTracking(autocapture = true)` chains
  `Thread.setDefaultUncaughtExceptionHandler` once per process: an uncaught exception is recorded as `level: fatal`
  (mechanism `uncaught_exception_handler`, not handled), written to disk before the handler before Tugboat's runs,
  and sent on the next launch (through the durable outbox under the crashed session when it is on; the dying process
  never sends the batch that holds it, so it is not sent twice). `messages =
  ErrorMessages.Drop` sends no exception messages; `buildId` defaults to `<appId>@<version>+<buildNumber>`. The
  session engine bounds every event (`evidence.error`); the Kotlin host now runs the shared
  `conformance/evidence/error` fixtures. A contract change in captured evidence when used.
  For the React Native adapter (BLE-658), behind `@TugboatAdapterApi`: `TugboatAdapters.captureException`
  records an error from its parts (type, message, raw stack per exception; mechanism, handled, fatal, build id),
  a fatal one on the uncaught exception path (on disk, then the outbox); `setUncaughtExceptionFilter` passes an
  uncaught exception on unrecorded (React Native's rethrow of a JavaScript error it already recorded).
- A tap that opens a screen hosting a new nested navigator records one `route_change` (BLE-934). The nested
  navigator's first push (a tab's stack mounted by a tab switch, a stack inside a pushed fragment) arrives while the
  change that showed its host still waits for its route capture, so the session engine folds it in: that change is
  named by the first screen (`route`, `navigatorId`, `routeInstanceId`, `routeStack`) and keeps its cause. Before,
  the first screen was a separate `route_push` with `causeOutcome: none`. A first screen that comes after the change
  was recorded is still a `route_push`. A contract change in captured evidence. No API change.
- A tap is linked to a screen change on a parent navigator (BLE-929, BLE-930). Nested fragment and `NavController`
  navigators send their host route (the hosting fragment or activity) on every fact and seed, and the session engine
  claims a tap for a change on the navigator it landed in or any ancestor: a tap in a tab's stack that opens a screen
  on the activity's root stack, or switches tabs, now has the tap as `causeEventId`. A sibling navigator's change
  is still refused. A contract change in captured evidence. No API change.
- A session start records one `session_start`, however many navigators are on screen (BLE-928). Every seed but
  the one the visible chain ends on (an activity task under its fragments or `NavController`, say) is sent
  `silent`: the engine registers its stack with no `route_change`. Before, each navigator with a stack recorded its
  own `session_start`. A nested navigator's first screen shown later is still a `route_push`: it names a screen the
  activity's own route does not. A contract change in captured evidence. No API change.
- A launch records one `session_start` too (BLE-928). A session started before any screen (`Application.onCreate`) seeded
  nothing, so each navigator's first screen was a `route_push`. The first screens are now held to the first frame
  that shows them and sent as seeds, all silent but the deepest, which records the `session_start` and asks for a
  frame of its own. If nothing can be seeded (a navigator whose host was never seen), the held changes go out as
  they were.
- Every `route_change` of a live navigation carries `causeOutcome` and the session schema is `11` (BLE-927, from the
  session engine).

## 0.1.9

- The first tap after a rotation or a multi-window resize has a `position` (BLE-625). The session engine now
  takes a forced capture as soon as the capture boundary changes, so the tap has a before-frame of the new
  boundary; before, it had no `beforeFrame` and no `position` until another capture landed. One extra frame
  (trigger `manual`) per boundary change, in the foreground only. No API change; the SDK already reported the
  boundary change.
- A drag on a list under a view that takes no touch is a `scroll` with the list as target, not a target-less
  `swipe` (BLE-783). React Native's debug builds draw a full-screen `DebuggingOverlay` above the app, so every
  drag on a list mounted without a layout pass (a horizontal `FlatList` with `pagingEnabled` on an onboarding
  screen, for one) was a `swipe`; a gradient or other decoration over a list does the same in a release build.
  The scrollables under the finger are now found as touch dispatch would find them: a view that takes no touch is
  passed over, and a scrollable takes the drag. An actionable view over a list still takes it. The same rule picks
  the scrollable for an edge drag's overscroll. Tap targets are unchanged. A contract change in captured evidence.

## 0.1.8

- `TugboatConfig.capturePixelRatio` (default `0.75`, unchanged), `captureMaxWidth`, `captureMaxHeight` (default
  `null`) and `degradedCaptureScale` (default `0.8`), with Flutter's `TugboatReplayConfig` names and meaning:
  JPEG pixels per dp of a replay frame, lowered so the frame fits the width and height limits, then times
  `degradedCaptureScale` while the screenshot budget is exceeded. The ratio is never above the window's
  density (no upscaling; bounded before the degraded scale, so a degraded frame still shrinks) and at most
  4.0. A non-finite, zero or negative ratio, a non-positive limit or a scale outside (0, 1] is the default,
  with a warning when a session starts. Mask rectangles (fractions of the frame) and pointer facts (dp) do
  not depend on it. The defaults capture exactly as 0.1.7. Flutter has no upper bound and checks the values
  only in debug builds; the defaults are the same.
- `engine.configure` now always states `capture.degradedScale` (0.8 by default, the engine's own default).
- The new parameters are last, so positional Java callers keep working.
- Walk pictures: a debuggable build launched with the intent extra `tugboat_walk_pictures=1` answers a walk's
  `adb shell am broadcast -a com.tugboat.WALK_PICTURE -p <package> --es requestId <id>` with a `PixelCopy` of the
  resumed activity's window (API 26+): the app's own pixels, full scale, lossless PNG, no masks, so no system bars. It is
  written to `<external files dir>/tugboat/walk-pictures/<id>.png` with `<id>.json` (`width`, `height`,
  `source: "sdk-native"`). A screen with a shown `SurfaceView` (video, maps, camera) is not pictured: `<id>.json` carries
  `error: "platform_view"`. Neither is a screen under another window (a dialog, a focusable popup, a system prompt, the
  notification shade): while the activity's window does not have focus, `<id>.json` carries `error: "other_window"`. Only a sender holding `android.permission.DUMP` (the adb shell) may ask; a build that is not
  debuggable never listens. No public API, capture contract or masking change.

## 0.1.7

- `CollectorConfig(apiKey)` delivers to Tugboat's collector, `CollectorConfig.DEFAULT_BASE_URL`
  (`https://collector.gettugboat.com`), as Flutter does. `CollectorConfig(baseUrl, apiKey)` is unchanged.
- `TugboatConfig.captureResultFrames` (default `false`) sets the engine's `interaction.resultFrames`
  (BLE-782; Flutter's `captureResultFrames`): a network call a tap caused waits for one frame with trigger
  `result`, and carries `relatedEventId` and `afterFrame`. Contract change only when turned on (a new frame
  trigger value, new `network_call` envelope fields); the collector must accept them first. With it off the
  `engine.configure` input is unchanged. The new parameter is last, so positional Java callers keep working.

## 0.1.6

- `MaskLevel.AllText` and `MaskLevel.SensitiveInputsOnly` (BLE-780), for Views and React Native; the default
  stays `AllTextAndMedia` and its masks are unchanged. `AllText` masks every `TextView` and editable field
  and no image. `SensitiveInputsOnly` masks secure inputs only: a field that obscures its value (a password
  transformation or input type), or whose input type is email address, phone number or visible password.
  At every level the content the SDK cannot see into (`WebView`, `SurfaceView` including `VideoView`,
  `TextureView`, a Compose host no region reads), `tugboatSensitive` marks, and a host classifier's
  `WholeView` and `WholeFrame` answers (React Native's root view, an unverified version, a missing mark)
  stay masked, as do the whole-frame fail-closed rules (`noDecor`, `noWindowSize`, `walkExhausted`,
  `animating`). A host classifier's `Text` and `Media` answers follow the level like a `TextView` and an
  `ImageView`. Compose regions (`tugboat-compose`) are not affected by the level in this release: they
  mask as at `AllTextAndMedia`. The level is read from `TugboatConfig.maskLevel` at `start`.
- `TugboatAdapters.restartWithMaskLevel(level)` (`@JvmStatic`, for the React Native adapter): `restart()` that
  also sets the level the new session masks at. A second `start` is ignored, so a React Native reload that
  asked for another level kept the first one; the adapter now applies the newest. No change for apps that do
  not call it.

## 0.1.5

- The fingerprint schema is now `8` (BLE-757), read from the engine as before
  (`tb_session_engine_fingerprint_schema_version()`). The React Native path grammar ships under schema 8;
  Android Views and Compose paths and hashes are unchanged, but anchors and the collector record carry
  `fingerprintSchemaVersion` 8, so Atlas corpora from this release are keyed under 8.
- Fix: a frame stored while the host was closing could stay in the host's frame table for good (BLE-755).
  `ConcurrentHashMap.clear()` does not remove an entry a concurrent put is still inserting, so the
  store-then-check-`closed` guard in `FrameHandleTable.put` could miss it (about 1 in 400 close races in a
  stress run). `put` and `close` now exclude each other. Internal; no API change.
- `Tugboat.stop()` and a closing host make one last, immediate attempt at a `session_end` that only a
  lifecycle `Retry-After` wait was holding back (BLE-754), as Flutter 0.12.16 does. Before, a `session_end`
  still waiting out the `Retry-After` (at most 10 seconds) when the host closed was never sent. The attempt
  ignores the wait, is not retried, does not block `stop()`, and its answer is not used; it runs on its own
  daemon thread, bounded by the request deadline, so closing the host's I/O executor does not interrupt it.
  The durable outbox records it like any other post. Other queued events and frames are still dropped. Needs
  the engine's `engine.dispose` rule (engine 0.1.2, compiled from this repository). No API change.
- `NetworkCall.complete` and `fail` have new overloads that also take `errorBodyUrlRules: ErrorBodyUrlRules?`
  and `requestUrls: List<RequestUrl>?` (BLE-623): the engine keeps the error body only for URLs the rules
  allow, with `tugboat_dio`'s `errorBodyDenyUrls` / `errorBodyUrls` semantics. For HTTP-client adapters
  (`tugboat-okhttp` 0.1.2 uses them); apps that finish calls themselves can too. The existing `complete` and
  `fail` (with their defaults) are untouched and binary compatible, so `tugboat-okhttp` 0.1.0 and 0.1.1 keep
  working against this version (`tool/ci/verify-android-published-adapters.sh` checks it against the
  published AARs). `RequestUrl` takes the ASCII host and the raw percent-encoded path; the engine
  normalises the path as Flutter does. Needs the engine's `evidence.networkCall` URL rules (engine 0.1.2,
  compiled from this repository).
- `Tugboat.health(onResult)` and `TugboatSinkHealth(pending, accepted, dropped)` (new public API, no
  change for apps that do not call it): the collector sink's counters, with the fields and meaning of
  Flutter's `TugboatSinkHealth`. The totals are for the whole process, so they survive a session ending
  and a new activation or `restart`, and a session still delivering after `stop` is counted until its
  engine is gone. `onResult` runs once, on the main thread, in any state (zero before the first
  session); a callback that throws is logged and never reaches the app or the engine thread. A host that
  `close` has stopped still answers a read until its shutdown runs. BLE-678.

- `TugboatAdapters.setMaskClassifier` (new adapter seam, no change for apps that do not set it): a
  host framework tells the mask walk how to treat a view: `Text`, `Media`, `WholeView` (the view over
  its bounds, nothing below it walked) or `WholeFrame`. An answer only adds coverage; a classifier that
  throws masks the whole frame (`walkExhausted`). React Native uses it for its own text, input and image
  views, for views it cannot classify, and for its root view (BLE-644).
- `TugboatAdapters.setListItemIndex(view, index)` (`@TugboatAdapterApi`, for the React Native
  adapter): a view carrying a list row's data index is one `[item:N]` segment of the path, in place
  of its own segment, so the same row has the same path before and after a scroll. Ordinals inside
  the row count from the row, and the row is not counted in its siblings' ordinals. It is stored in
  the new view tag `R.id.tugboat_list_item_index`. The row wrapper is never a fallback tap target (a
  tap on its empty area resolves to the nearest kept ancestor, as on iOS). BLE-729.
- `TugboatAdapters.setViewRouteKeyProvider` and `reportNavigation(factsJson, seedsJson, focusedRoute,
  routePathsJson)` (new `@TugboatAdapterApi` seams, no change for apps that do not set them): a host
  marks each screen container with its route key, and a tap is rooted at the route of the nearest
  marker above the hit view, else at the focused route. A tab bar or a JS header, which sits outside
  the focused leaf screen, keeps the route that encloses it, so one control has one fingerprint on
  every tab. The marker is only read: no path segment, no kept view. React Native sends it as
  `nativeID` `tugboat-route:<route key>` (`Tugboat.screenLayout`). BLE-738.

- Interactions right after a navigation keep their position (BLE-743). A tap, swipe or scroll inside the
  route-settle window (before the new screen's `route_change` capture lands) now has `payload.position`
  (and `endPosition`, `delta`) from the capture boundary, with no `beforeFrame`. Comes from the engine
  (engine 0.1.2, compiled from this repository); no Kotlin API or ABI change.

## 0.1.4

- `TugboatAdapters.reportNavigation(factsJson, seedsJson, focusedRoute)` and
  `clearHostNavigation()` (`@TugboatAdapterApi`, for the React Native adapter): a host that names its
  own routes sends the engine's `navigation` facts, the `session_start` seeds of every navigator
  and the route path every tap anchor is rooted at. The seeds are kept and replayed at every
  session start, and nothing depends on an activity, so a recreated or paused activity loses no
  screen. With `setHostNamesScreens(true)`, no fragment or activity navigation reaches the engine
  (only a `NavController` destination named with `Tugboat.setScreen`), and a tap's route key is the
  host's route, else `rn:root` (low confidence). BLE-687.
- Session engine: a route removal that reveals no new route (the departing route is not the visible
  one, or a route the engine never saw) still drops the routes it names from the navigator's stack,
  with no `route_change`. Before, the next push reported a stale `routeStack` and `stackRevision`,
  and an unknown departing route removed the visible one. BLE-739.

## 0.1.3

- React Native paths use portable role tokens. `TugboatAdapters.setViewTokenMapper` (new seam, no
  change for apps that do not set it) names a view's path token; `ReactNativeIdentity.mapper`
  builds one from the host's own "is this a React Native view" check, and `roleToken` maps React
  Native's native views to `View`, `Text`, `Image`, `Scrollable`, `TextInput`, `Switch`,
  `Pressable` and `Node`, so a React Native tap path reads `Pressable#pay/Text#0` instead of
  `ViewGroup#pay/TextView#0`. Views that are not React Native views keep their platform token.
- With a mapper set (React Native apps only), the evidence contract also changes:
  - The tap alias (`tag`, `tagFingerprint`) is the nearest usable `testID` (or Tugboat tag) at or
    above a React Native target; resource-id names never give one.
  - The tap target is the nearest `Pressable`, `TextInput` or `Switch`, else the nearest kept
    view; a `Text` or `Image` is not a target while one encloses it.
  - A view the mapper does not know inside a `TextInput`, `Switch`, `Image`, `Text` or
    `Scrollable` is part of that component (transparent): no path segment, no ordinal, and a tap
    on it is a tap on the component.
  - A path in a window other than the activity's (a `Modal`, a dialog) starts with `Window#modal`.
  - A `View` or `Node` is a path segment only with a usable `testID`; a React Native
    `WebView`, `SurfaceView` or `VideoView` without one is no segment, and a tap on it that is not
    clickable falls to the nearest kept view.
  - The scene inventory uses the same kept and transparent rules as the path: an untagged React
    Native view of an unlisted class (an `ImageView` or `TextView` subclass, or one that is only
    context-clickable or `Checkable`) is no inventory entry, so no entry carries an ancestor's
    fingerprint.
  Native Views and Compose are unchanged, and the fingerprint schema version is unchanged.
- `ReactNativeIdentity.usableTestId`: a `testID` built from data is not a usable name: four or
  more digits in a row, an all-digit value, a UUID, sixteen or more hex digits in a row, an `@`,
  or more than 64 UTF-8 bytes (not characters).

## 0.1.2

- A `route` capture now waits for the transition to settle, as Flutter's route barrier does (BLE-577).
  The engine waits `transitionMs` (0 on Android) plus `settleDelay`; if a legacy `Animation` or a
  `LayoutTransition` is still running in the window then, the capture waits until two consecutive frames
  find none, at most 3 s, and then captures (a window still moving is masked whole, as before). Nothing
  moving: captured at once. Other triggers never wait. Fragment, activity and Compose transitions that
  use property animators are not seen by this probe.
- No session rule changed: one session per app lifetime, as Flutter (see `docs/design/capture-and-fingerprint.md`,
  "Native SDKs").
- `network_call` evidence is stamped with the call's finish, as Flutter does (`atMs`; it was the
  start). `durationMs` is unchanged. This is the session engine's change; it also ships in the
  Apple `TugboatSessionEngine` when that pod is next released.
- A `network_call` with a non-ASCII method is recorded with the method upper-cased exactly as Dart's
  `String.toUpperCase` does, for every script (`gét` is `GÉT`; the engine's table is generated from
  Dart), where it was dropped. The 16-unit limit applies after upper-casing.

## 0.1.1

- `Tugboat.restart()` (new public API): ends the running session (`session_end`) and starts a new one on
  the same config with a fresh `idSeed`, so a new session id. The activation request, user id and traits
  carry over; the state goes `active` to `starting`, never `stopping`. It does nothing while dormant. The
  React Native adapter calls it when a JavaScript reload runs `start` again.
- A `start` after the first activity resumed (React Native starts the SDK from JavaScript) now prints
  `TUGBOAT_LAUNCH` for that activity, with the session id. It used to wait for the next resume. The
  session already adopted the resumed activity (window, masks, first screen) when observation was
  installed early (`TugboatAdapters.install`).

## 0.1.0

Published on Maven Central. The native Android SDK for Views apps: public facade, engine
wiring, window capture, and the Android Views adapter.

- A drag that starts while a `ScrollView`, `HorizontalScrollView` or `NestedScrollView` is still
  flinging (React Native's `ScrollView` and `FlatList` too) is a `scroll` with that
  list as target, as in Flutter, and an edge hit right after a fling carries
  `overscrollCount`. The finger down now ends the fling's scroll, so the drag sends
  a new `start` (a scroll already in progress sends none, and the drag was a
  target-less `swipe`). A `ListView` is unchanged. A contract change in captured evidence.

- `TugboatConfig.sdkVersion` (optional): the `X-Sdk-Version` of every collector
  request, for a wrapper that reports its own package version, as Flutter does.
  Blank, null or with control characters keeps this library's version.

- A drag on a `ScrollView`, `HorizontalScrollView`, `NestedScrollView` or
  `ListView` (React Native's `ScrollView`, `FlatList` and carousel too) is a
  `scroll` with the scrollable's anchor, as in Flutter. Two causes made it a
  target-less `swipe`: a list on a screen mounted after the last discovery walk
  was never tracked (React Native adds and sizes views without a layout pass,
  so discovery was never asked again), and a quick drag could lift before the
  frame that noticed the offset change, so the scroll `start` came after the
  pointer was released. The scrollables under the finger are now registered at
  the finger down, and offsets are read at the lift. A `RecyclerView`
  not yet discovered gets its scroll listener at the finger down; its scroll
  facts are otherwise unchanged. A flick whose offset first moves after the
  lift is still a `swipe`. A contract change in captured evidence.

- A `ScrollView`, `HorizontalScrollView`, `NestedScrollView` or `ListView`
  (React Native's `ScrollView` and `FlatList` too) reports an overscroll the way
  a `RecyclerView` does (Flutter may count more than one per drag): a drag past the touch slop that moved
  nothing, on a scrollable that cannot scroll further in the drag's direction,
  sends `start`, `overscroll`, `end` once, so the scroll event carries
  `overscrollCount: 1`. Such a drag was published as a `swipe` before and is
  now a `scroll` (as in Flutter). Other scroll events are unchanged.

- Views anchors match the Flutter adapter: a switch reports role `switch` (not
  only `android.widget.Switch`: React Native's `ReactSwitch` and AndroidX
  `SwitchCompat`, `SwitchMaterial` and `MaterialSwitch` too, matched by class
  name); a text field reports actions `["input"]` only (it was `input`,
  `longPress`, `tap`); a view name or `testID` containing `%`, `#` or `/` is
  percent-escaped in `canonicalPath` (`%25`, `%23`, `%2F`), so the path stays
  parseable. Names without those characters are unchanged.

- A pop back to a screen several levels down (`Tugboat.setScreen` with an
  instance id already on the stack, a `NavController` `popBackStack` to an
  earlier destination, or several fragments popped at once) is one `pop` fact
  that names the screens in between (`skippedInstanceIds`, engine change
  BLE-709). `routeStack` is the remaining screens, `fromRoute` the screen that
  was on top, and the causing tap is kept. Before, the in-between screens
  stayed in `routeStack` and later routes stacked on them. A contract change.

- Seams for the React Native SDK (no change for apps that do not use them):
  `Tugboat.setScreen(name, instanceId = name)` names the current screen
  without a `NavController` (a push, or a pop to an instance id already on the
  stack, plus the route key). `TugboatAdapters` (adapter opt-in) gains
  `install(application)` to observe activities before `Tugboat.start`,
  `setViewNameProvider` (a name for views with no resource-id name, for
  example a `testID`), and `setFragmentFilter` (fragments not tracked, by
  class name).

- React Native seam: `TugboatAdapters.setHostNamesScreens(true)` (adapter
  opt-in) for a host that names its own screens with `Tugboat.setScreen`: no
  activity route is reported, so the session's first route is the first screen
  named, sent as the `session_start` seed as in Flutter (not the activity
  followed by that screen). The host names it after the first frame, so the
  seed asks the engine for a frame of that screen (`captureFrame`). An app that
  never names a screen then reports no routes. Off by default: apps that do not
  call it are unchanged.
- Taps carry `routeKey` (the route key the fingerprint was hashed under) as in
  Flutter. The engine reads it from the anchor's `fingerprintParts`; the Views
  adapter already sent it. Needs the engine in this tree (`capture-runtime`
  built from it).

- Host cleanups (BLE-664): when the engine host disables itself (a fatal
  engine status), the outbox drainer and every observer stop, which ends the
  per-frame fact encoding; a closed host takes no post without releasing its
  frames. The `session_start` fields are checked once per start. The
  fingerprint schema version in `targetAnchor` is read from the engine
  (`tb_session_engine_fingerprint_schema_version`, through a handle-free JNI
  binding) instead of a hard-coded 6. Needs `capture-runtime` 0.3.1.
- Fingerprint schema 7 and alias confidence (contract change: identity,
  BLE-670): anchors carry `schemaVersion` 7, the engine's
  `tb_session_engine_fingerprint_schema_version()`, as Flutter 0.11.0+. The
  hash is unchanged; schema 7's Flutter canonical-tree rules do not apply to a
  Views path. A tag or resource-id alias no longer raises confidence: the path
  is `medium` with its own id or in a list item and `low` otherwise (it was
  `high` with an alias), as Flutter 0.12.x. A target anchor is never `high`.
  The collector `session_start` `appInfo` carries `installationId` and frame
  uploads carry `frameMetadata.triggeredAt` (Flutter 0.11.5 and 0.12.3).
- Session and event ids, installation id (contract change: identity, BLE-618):
  session ids are `session-<UUIDv4>` and event ids `event-<UUIDv4>` (were
  `session-<epoch microseconds>` and `event-<counter>`), as Flutter 0.12.3;
  the host sends the engine 32 fresh random bytes (`session.start.idSeed`)
  per session. `AppInfo.installationId` now defaults to `""`: when blank the
  SDK mints a random UUID on first launch, keeps it in
  `filesDir/tugboat/installation_id` (where Flutter keeps it), and sends it as
  `appInfo.installationId`, as Flutter 0.11.5. The file is read or written on
  the engine thread, before `session.start`, never on the main thread. A
  non-blank host id wins. `TUGBOAT_LAUNCH` / `TUGBOAT_HEALTH` print the new
  `session-<UUIDv4>` id.

- Capture cadence matches Flutter 0.11.0 (contract change, BLE-621): with
  `emitSceneInventory`, `scene_inventory` events carry `trigger`, `surface`,
  `viewport`, `scroll` and per element `visibleFraction`, `tag` and
  `positional`, and a settled re-sample follows each inventory: the engine
  asks (`scene.watch`, `scene.sample`), the adapter reports drawn frames of the
  foreground window (at most one per 100 ms, only while the watch is armed)
  and answers with the visible route's inventory. A page with nothing to list
  yet reports an empty inventory so it is watched. An unchanged structure
  skips the walk only while the watch is armed and the frame is not a tap,
  gesture or scroll moment. `engine.configure` sends
  `capabilities.resampleSettledInventory` with `emitSceneInventory`; there is
  no public switch to turn the re-sample off yet. Needs no collector change:
  `explorationRunId` is in the event schema and a frame's `trigger` is free
  text. There is no WebSocket transport.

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
- Frame backend name (contract change: `frameMetadata` values):
  `requestedBackend` and `resolvedBackend` are `androidPixelCopy`, no
  longer `nativeCpuExperimental`. Needs a collector that accepts the native
  backend names (pmkit-collector#38); an older one rejects every frame
  upload with 400.
- Overlay windows: frames captured while a dialog, sheet, or focusable menu
  of the activity is showing keep activity masks, add `overlayWindow` to
  `maskCoverage.reasons`, and add an overlay token to the structure
  signature, so they are never coalesced with overlay-free frames. Detected
  by focus loss while resumed and, on API 29+, owned `WindowInspector` roots.
- Dialog windows: `input.pointer` (with tap evidence), `systemInput`, and
  `focus` facts from the activity's dialog windows, found through public API
  only (`findViewTreeLifecycleOwner()`: every `ComponentDialog`, including
  AppCompat and Compose dialogs and material3 `ModalBottomSheet`, and every
  `DialogFragment`). API 29+: found when the activity window loses focus
  (`WindowInspector` roots); every API level: `DialogFragment` lifecycle.
  Positions are in the activity's space; anchors stay under the activity's
  route (evidence semantics: a tap's anchor may name a target its
  `overlayWindow` before-frame does not show). Framework `android.app.Dialog`
  without a fragment is a known gap. No message-shape change.
- Restart below another SDK's window-callback wrapper (PR #100 review):
  Tugboat's wrapper that cannot be removed because another SDK wrapped the
  callback above it goes inert when its session ends, and the next session
  (`start` after `stop`, or `activate` after `deactivate`) takes it over, so
  taps, keys and focus are recorded again on activity and dialog windows.
  Before, they stopped for every activity alive at the restart.
- `start` refuses a collector URL that is not an absolute `http`/`https` URL
  with a host (logged as `collector.baseUrl`, config not stored), as the
  Apple host does. Before, such a URL started and every request failed.
- Public API (`com.tugboat.android`): `Tugboat.start(application,
  TugboatConfig)`, `setUserId`, `setTraits`, `stop`, `trackNavigation(navController)`
  (Jetpack Navigation, `compileOnly`), `View.tugboatTag`,
  `View.tugboatSensitive()`; `TugboatConfig`, `CollectorConfig`, `AppInfo`,
  `MaskLevel`, `emitSceneInventory` (default false). Idempotent start;
  nothing throws into the app.
- Activation lifecycle matches Flutter (contract change):
  `TugboatConfig.enabled` defaults to `false` and means dormant until
  `Tugboat.activate(activationRequestId)` (no engine, window callbacks,
  threads, or network; only process-scoped activity lifecycle callbacks);
  `true` starts a session at `start` with no activation request id.
  `activate` with a new id ends the session and starts one carrying the id
  (new session id and `sessionEpoch`); the same id is a no-op; an `activate`
  before `start` applies at `start`. `Tugboat.deactivate()` fences evidence
  on the calling thread, ends the session, and keeps an `enabled = true`
  config dormant until the next `activate`. `stop()` (not Flutter's
  `disabled`) also clears any activation request. Read-only
  `Tugboat.lifecycleState` (`TugboatLifecycleState`), `isActivated`, and
  `activationRequestId`. A session that starts while an activity is resumed
  attaches to it at once (taps, captures, navigation seed);
  `trackNavigation` after a dormant `start` keeps the controller's stack.
  `TUGBOAT_LAUNCH` prints at the first resume with launch extras whatever
  the state (as the Flutter host prints at config time); `TUGBOAT_HEALTH`
  reports the state's Flutter name, `activationRequestId`, and the running
  session's `captureSessionId` as they are when it prints; only `stop()`
  cancels it. `start` refuses (and does not store) a config missing a
  required `session_start` field. A session that fails to start is dormant
  and keeps the activation request (the same id retries). Any new request
  (a `deactivate` then `activate` of the same id included) ends the session
  and starts a fresh one; the fence closes in-flight network calls. The
  user id, traits, and event hooks feed every session.
- Durable outbox (ADR 0009 phase 3e; host only, no engine change):
  - `TugboatConfig.durableOutbox` (default `false`) keeps every collector
    request not yet confirmed in `noBackupFilesDir/tugboat/outbox/v1/`: one
    entry per lifecycle post, event batch, and frame. Entries hold masked
    JPEGs, the same bodies, and a salted HMAC of URL, app id, and key, never
    the key.
  - It replays them in a later session, including after a restart, with a
    `Tugboat-Delivery-Key` header. Replay runs only while a session runs, on
    its own thread beside the engine's request, oldest first.
  - Backoff is 2 s × 2^(n − 1) up to 5 min, or `Retry-After` (capped at
    5 min). `outboxMaxAttempts` (8) counts replays only.
  - Bounds: `outboxMaxBytes` (20 MB), `outboxMaxEntries` (1000),
    `outboxMaxAgeMs` (72 h). Every `start` with the outbox on, dormant
    included, runs a disk-only sweep.
  - `start` with the outbox off wipes it; a dormant start does not. New
    `Tugboat.clearPendingData()` wipes it at any time. After a wipe, senders
    from before it write nothing more.
  - Unreadable files are skipped, never deleted. With the outbox on,
    `paused` also posts `transport.flush`.
  - One `outbox pass …` log line per replay pass (tag `TugboatOutbox`).
- `View.tugboatSensitive()` (Java `TugboatViews.tugboatSensitive(view)`):
  the view and every view below it are always masked, each view drawn
  outside the marked bounds at its own bounds; one rect per view. Mask-only:
  taps, paths, and fingerprints are unchanged. No un-mark (fails safe).
- Config: `captureDiagnostics` (engine capability), optional
  `explorationRunId` on `session.start` when set. `activationRequestId` is
  no longer a config field: it comes from `activate`.
- Locale: `locale.set` on primary locale change (`onConfigurationChanged`),
  deduped, unregistered on `stop`.
- Native scene inventory: when `emitSceneInventory` is true, the Views
  adapter sends `scene.inventory` after each captured frame (the
  post-navigation route capture covers route changes) for the route of the
  visible content (the deepest shown, resumed fragment, such as a
  `NavHostFragment`'s destination or the current `ViewPager2` page, else the
  activity; a fragment paused at `STARTED` while its host is resumed is
  skipped; activity-level chrome outside it, such as a `Toolbar` or
  `BottomNavigationView`, is not inventoried); the engine
  records deduped `scene_inventory` (`nativeSceneInventory` capability). A
  frame of a window without Compose hosts whose structure signature matches
  the route's last emitted inventory is not walked (a view that only becomes
  clickable is then missed); windows with Compose hosts are walked on every
  captured frame. `FLAG_SECURE` windows have none. The walk collects at most
  500 elements and sends the candidates found as `totalElements`.
- Coded events and manual network calls: `Tugboat.eventHook(source,
  parameterPolicy).record(name, parameters)` (`external_event`) and
  `Tugboat.beginNetworkCall(method, route)` with `complete(statusCode,
  attemptCount, errorResponseBody)` / `fail(NetworkFailure, …)`
  (`network_call`), with `ParameterPolicy` `allowAll` (default), `namesOnly`,
  `allowList`, `transform` + `DROP`. Callable from any thread, timed on the
  calling thread, one finish per call, no-ops while not started. Kotlin runs
  the transform and encodes the values; the engine (`evidence.externalEvent`,
  `evidence.networkCall`) applies the policy, the limits, and the error-body
  rule, as Flutter does.
- HTTP-adapter seam (`com.tugboat.android.adapter`, opt-in
  `@TugboatAdapterApi`, not app API) for `tugboat-okhttp`:
  `HttpErrorBody.jsonText` / `text` as an `errorResponseBody` (the encoder
  sends `{"jsonText": …}` whole, or `{"value": …}` as a text body),
  `TugboatAdapters.isAcceptingEvidence`, and `tapEvidenceForTesting`. The
  `jsonText` conformance fixtures now run through this path (JVM and device).
- Docs: `View.tugboatTag` has no accessibility option. UI test tools read
  the resource-id from `android:id`, which the resolver already uses as the
  alias fallback; no `AccessibilityDelegate` is installed (it would replace
  the app's).
- Engine wiring: `engine.configure` with every `session_start` field the
  collector requires (start is refused and logged when one is blank),
  `limits`, the adapter's `gesture`, `capture.answerTimeoutMs` 5000,
  `collector.enabled`, `focusChanges` / `systemInput` / `captureDiagnostics`
  capabilities;
  `session.start`; `ProcessLifecycleOwner` to `app.lifecycle`
  (`androidx.lifecycle:lifecycle-process`, the one new runtime dependency);
  `identity.set` / `traits.set`; adapter facts as per-frame batches with
  `navigation` facts on (engine phase 3d).
- `trackNavigation` destinations are `navigation` facts on a navigator
  nested under the activity's (`route_change` per destination, route names
  without arguments). Once the SDK has started, the NavController listener
  updates process-scoped stacks even while the SDK is stopped; the next
  `start()` seeds the current destination. Destinations reported before the
  first `start()` are not seeded: that stack is discarded when observation
  installs, and the next destination change is a `push`.
- Adapter `start()` emits `session_start` snapshots in tree order
  (background tasks first, visible chain last) so the engine's visible route
  matches the foreground screen. A navigator whose host route is in no stack
  is not seeded.
- Focus is reported once per frame where it settled: a Compose host taking
  View focus before its text field does is one `text_input`. Focus is
  app-wide: a window that becomes active (its activity resumed) reports
  its focus, so leaving a focused field for another activity is
  `focus_changed none|other`; only the active window reports.
- `stop()`: `session.end`, then `engine.dispose` and handle destruction once
  the `session_end` post settled (bounded at 25 s).
- Capture: `capture.request` answered with `capture-runtime` window capture
  (`capture-runtime` 0.3.0 is now a dependency). Masks, the motion check,
  the structure signature, and the boundary are taken on the main thread
  immediately before `PixelCopy.request` (`WindowMaskSupplier`), filled
  before encoding; `androidPixelCopy` for both backend fields; every
  overlapping request answered by id; the `initial` capture waits up to 3 s
  for a foreground window; `surface` facts from the foreground decor view.
  Masks fail closed (whole frame) while a legacy view animation or
  `LayoutTransition` runs. The mask walk reports its coverage
  (`precise` / `wholeHost` / `wholeFrame` and reasons) and hashes class, id,
  visibility, and checked / selected / activated state into the structure
  signature. Every captured frame carries `maskCoverage` (the engine records
  a `capture_masking` diagnostic), and a secure window is answered `failed
  secureWindow`. `MaskCoverageReason` uses only the engine's
  reason names (`noDecor`, `noWindowSize`, `walkExhausted` replace
  `treeUnreadable` / `regionUnreadable`; `webView`, `surfaceLayer` added).
- Collector contract test (instrumented, real engine): `session_start` body
  and `frameMetadata` backends.

- Views adapter (internal): `input.pointer` (dp, unique contact ids, tap
  evidence at the down position), `scroll`, `navigation`, `focus`, and
  `systemInput` facts, batched once per frame; Android Views identity
  (platform-class tokens, resource entry names, list items, route keys,
  `tugboatTag` alias, `toolkit: "view"`); mask rectangles for
  `allTextAndMedia` with fail-closed bounds (including Compose hosts).
  androidx `core`, `fragment`, and `recyclerview` are optional
  (`compileOnly`). `navigation` facts are held back until engine phase 3d.
- Toolkit-region seam (`com.tugboat.android.toolkit`, opt-in
  `@TugboatToolkitApi`): a module such as `tugboat-compose` registers a
  `ToolkitRegion` that resolves taps, the scrollables under a touch, masks
  (`Rects` / `WholeHost` / `WholeFrame`), and focus inside its host views.
  The Views adapter consults it before its own rules and before the
  fail-closed Compose host rule (now `AndroidComposeView` only); region
  hosts are kept views with their own path token; anchors carry the
  region's `toolkit`. `WindowMasks` reports `MaskCoverage {mode, reasons}`
  per capture.
- Route patterns lose their arguments in `DestinationTracker`
  (`checkout/{id}?step={s}` is `checkout`), one route key for Views,
  Compose, and navigation facts.
- `libtugboat_engine.so`: the session engine (`core/session-engine`) built
  with `c++_static`, plus a JNI bridge (`create`, `submit`, `destroy`) that
  copies each engine response into a Java `byte[]`. No exception crosses
  JNI.
- Engine host: one handle driven from one `tugboat-engine` thread. Facts are
  posted with their own `at`. A non-`ok` status drops the message and releases
  its frame handles. Repeated `internal_error` shuts the host down.
  Shutdown first submits `engine.dispose` (the engine reports undelivered
  work), honouring its `frame.release` but starting no new IO or timers.
- Effect executors:
  - `timer.schedule` / `timer.cancel` (uptime clock);
  - `http.send` (`HttpURLConnection`, Flutter collector headers and
    multipart layout, `timeoutMs` as a total deadline, a response body of
    at most 64 KiB cut at a UTF-8 boundary, and statuses outside 100–599
    reported as `error`, so the engine never rejects a `transport.result`);
  - `frame.release` (frame handle table).
- `HttpExecutor` forwards a trimmed `Retry-After` on `transport.result` (at most
  128 bytes); a longer value is dropped so the engine never rejects an
  otherwise valid answer.
- Device Farm exploration tooling: when `tugboat_emit_scene_inventory` or
  `tugboat_accept_action_context` is enabled on the first resumed activity
  whose intent carries the extras, log `TUGBOAT_LAUNCH` once per process and
  `TUGBOAT_HEALTH` ten seconds later (`Log.i`, tag `Tugboat`). Includes
  `captureSessionId` from the `session.start` wall clock when the host is still
  running at the health tick. Never logs collector URL or secrets. Intent extra
  `tugboat_collector_base_url` is ignored in v1 (known gap; see README).
