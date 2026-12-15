# Changelog

## 0.0.20

Released 2026-12-15 on npm (`react-native-v0.0.20`, main at 9fa25a5). The tap identity gate ran on iOS only (GATE PASS); the
Android half was not run because no Android device was connected.

- **Breaking:** the collector base URL is now required, with no built-in default. `collector.baseUrl` is no longer
  optional in `Tugboat.start`: without it (missing, null or blank), `start` warns and does nothing. Pass your
  collector's URL. The native modules no longer fill in a default either.
- Error tracking (BLE-658), off by default: do not use it until the collector accepts `error` events.
  `Tugboat.captureException(error, properties?)` records a handled JavaScript error (`manual`), once
  `errorTracking` is set in `start` (without it, nothing is recorded), with its `error.cause` chain, each one's raw Hermes stack and its message. `errorTracking: { autocapture: {
  uncaughtExceptions, unhandledRejections }, messages, buildId }` chains `ErrorUtils.setGlobalHandler` (`js_global`;
  a fatal error is on disk before React Native's handler runs) and Hermes' promise rejection tracker
  (`unhandled_rejection`), always calling the handler and tracker that were there before, and turns on the native
  SDKs' uncaught exception capture. `buildId` (default `<appId>@<version>+<buildNumber>`) names the bundle the
  stacks are symbolicated against. A new synchronous native method, `captureException`. A contract change in
  captured evidence when used. Needs `tugboat-android` 0.2.0.
- A navigator that appears late folds into the route change that showed it (BLE-934). Its silent seed arrives
  while its host route's change still waits for its route capture, so the session engine names that change by the
  navigator's top screen: `navigatorId`, `routeInstanceId` and `routeStack` are the nested navigator's. The route
  name is unchanged (the parent's fact already named the host route by its focused leaf). A contract change in
  captured evidence.
- A tap is linked to a screen change on a parent navigator (BLE-929, BLE-930). Each nested navigator sends the key
  of the route that hosts it, and the session engine claims a tap for a change on the navigator it landed in or any
  ancestor: a tap in a tab's stack that opens a root screen (a paywall), a tab tap right after that screen closes, and
  a tab switch from inside a tab now have the tap as `causeEventId` (Expo Router included). A sibling navigator's
  change is still refused. A contract change in captured evidence.
- One `session_start` per session, and a navigator that appears later records nothing for its first screens
  (BLE-928). Every seed but the one the visible chain ends on is sent `silent` (Expo Router's root wrapper, a hidden
  tab), so a session start records one `session_start`, not one per navigator. A navigator first seen after that (a
  lazy tab, the tabs that appear after sign-in, a stack inside a screen just shown) is seeded silently instead of
  pushed: the parent's own `route_replace` or `route_push` already names the screen by its focused leaf, so the
  `(tabs)/index -> (tabs)/index` `route_push` that followed it is gone. A contract change in captured evidence.
- Every `route_change` of a live navigation carries `causeOutcome` and the session schema is `11` (BLE-927).
- Pins `tugboat-android` 0.2.0; iOS compiles the Swift host 0.2.0.

## 0.0.18

- The first tap after a rotation or a window resize has a `position` on Android and iOS (BLE-625; `tugboat-android`
  0.1.9, Swift host 0.1.5): the session engine takes a forced capture as soon as the capture boundary changes, so the
  tap has a before-frame of the new boundary. One extra frame (trigger `manual`) per boundary change, in the
  foreground only.
- `Tugboat.start({ capturePixelRatio, captureMaxWidth, captureMaxHeight, degradedCaptureScale })` (Android and iOS),
  with Flutter's names and meaning: JPEG pixels per dp of a replay frame (default `0.75`, unchanged), pixel limits
  that lower it, and the scale applied while screenshots exceed their budget (default `0.8`). Raise
  `capturePixelRatio` (1.5, say) when replay text is too small to read. The ratio is never above the screen's own
  pixels per point and at most 4. A value that is not usable (a wrong type, not a positive number, a scale outside
  (0, 1]) is the default, with one warning; both native modules check the values again. Masks and tap positions do
  not depend on them. Read by the first `start` of the process: a JavaScript reload keeps them. See
  "Frame resolution" in the README.
- Android: a swipe on a list under a view that takes no touch is a `scroll` with the list as target, not a
  target-less `swipe` (BLE-783). In a debug build React Native's `DebuggingOverlay` covers the whole app, so
  every drag on a list mounted after the screen's first layout (a horizontal `FlatList` with `pagingEnabled` on an
  onboarding screen, for one) was a `swipe`. From `tugboat-android` 0.1.9.
- Pins `tugboat-android` 0.1.9 and `tugboat-okhttp` 0.1.2; iOS compiles the Swift host 0.1.5.

## 0.0.17

- `collector.baseUrl` is optional: left out (or null), `Tugboat.start` delivers to Tugboat's collector,
  `https://collector.gettugboat.com`, as Flutter does. Both native modules default it too. A given `baseUrl`,
  an empty one included, is used as before.
- Expo's `fetch` on iOS is recorded (BLE-745, iOS only; contract change). `expo/fetch` builds its own `URLSession`, so
  React Native's native recorder never saw it and a default Expo app on iOS recorded no `fetch` call.
  `Tugboat.start` now wraps the global `fetch` in JavaScript when the platform is iOS, `captureNetwork`
  is not `false` and the global is Expo's (Expo marks its globals; React Native's own `fetch`, as with
  `EXPO_PUBLIC_USE_RN_FETCH=1`, and a bare app are never wrapped: they are recorded natively already, so
  there is one event per call). The wrapper reports through two new TurboModule methods (`beginFetchCall`,
  `endFetchCall`, no-ops on Android) into the Swift host's existing `Tugboat.beginNetworkCall`, with the
  route rules and `networkAllowHosts` of the native path. It does not touch the request: arguments, the
  `Response` and its body stream are the app's own, and the returned promise is derived from the original (same `Response`, same error object; an unhandled rejection is still reported). Only scheme, host and path leave
  JavaScript (never the query, fragment or user info). Outcomes: a response (its status), `network_error`,
  or `cancelled` (the signal was aborted). Idempotent across `start`, Fast Refresh and reload; `stop`
  restores the original `fetch` if it is still ours. New `Tugboat.wrapFetch(fetch)` for a direct
  `import { fetch } from 'expo/fetch'` (a pass-through on Android, for a wrapped function and for React
  Native's own `fetch`). Limits: no error body for these calls, the call ends at the response headers, and
  a `fetch` reference captured before `Tugboat.start` is not recorded. No `URLProtocol`, no provider hook,
  no `URLSession` swizzle, and no `platforms/apple` change. `networkRoutes`, `networkUnmatchedRoutes` and `networkAllowHosts` apply to the wrapper. A library that wraps `fetch` before `Tugboat.start` hides Expo's mark, so nothing is recorded.
- `captureResultFrames` (default `false`, Android and iOS; BLE-782): a `fetch` or `XMLHttpRequest` a tap caused
  waits for one frame with trigger `result`, and its `network_call` carries `relatedEventId` and `afterFrame`.
  Contract change only when turned on (a new frame trigger value, new `network_call` fields); the collector must
  accept them first. Android now pins `tugboat-android` 0.1.7 (not on Maven Central yet).

## 0.0.16

- Android exploration mode (BLE-784). `Tugboat.start` takes `emitSceneInventory` (send the scene inventory
  and its settled re-sample) and `explorationRunId` (named on `session.start`), passed to `tugboat-android`.
  iOS ignores both for now.
- `deviceFarmOverrides` (default `false`) matches Flutter's `withDeviceFarmOverrides()`. When `true`, the Android
  module reads the launch activity's extras: `tugboat_emit_scene_inventory` and `tugboat_accept_action_context`
  (`1`, `true` or `yes`, any case) force `enabled` and are OR-ed into the config (the host has no
  `acceptActionContext` option yet, so that one only forces `enabled`); `tugboat_automation_run_id` is only
  logged; `tugboat_collector_base_url` applies only in a debuggable build and only for a local `http` host
  (`127.0.0.1`, `localhost`, `10.0.2.2`; no path, query or credentials). Off by default: the extras are then not
  read. iOS ignores it for now. A flag of the wrong type counts as off.

## 0.0.15

- `Tugboat.start({ maskLevel })` takes `'allText'` and `'sensitiveInputsOnly'` besides the default
  `'allTextAndMedia'` (BLE-780), on Android and iOS. `'allText'` masks all text and every input, and
  leaves images visible. `'sensitiveInputsOnly'` masks only secure inputs (`secureTextEntry`, email and phone
  keyboards, visible password) and leaves other text and images visible. At every level web views,
  video and other surfaces the SDK cannot see into, `<Tugboat.Sensitive>` marks and the fail-closed rules (an
  unverified React Native version, a mark with no native view) stay masked. Any other value, of any type, becomes
  `'allTextAndMedia'` with one warning, never a narrower level. The default behaves as in 0.0.14. Android
  needs `tugboat-android` 0.1.6. After a reload, the level of the newest `start` applies (Android and iOS).
- Android: the module reads `maskLevel` (it ignored it before) and passes it to `tugboat-android`, also when a
  reload recreates the JavaScript context (`TugboatAdapters.restartWithMaskLevel`).

## 0.0.14

- The minimum is now React Native 0.81 and Expo SDK 54 (BLE-778), down from 0.88 and SDK 58: the peer
  dependency is `react-native >=0.81.0` (`expo` stays optional). The New Architecture must be on (0.81 still
  allows turning it off). The package builds and runs on 0.81 on Android and iOS, and the Expo config plugin
  accepts Expo 54. The README has install notes for apps on Xcode 27 / iOS 27 (neither problem is caused by
  this package): bare 0.81 needs `CLANG_CXX_LANGUAGE_STANDARD = c++17` for the `fmt` pod, and any app must
  adopt the UIScene lifecycle or iOS 27 traps at launch (Expo 54 uses precompiled React Native and needs
  no `fmt` change). `react-native-screens` 4.30.x fails codegen on 0.81; 4.16.x works.
- Legacy architecture (BLE-775, Android and iOS): the package supports the New Architecture only. An app that runs the
  legacy architecture (no Fabric, not bridgeless) now gets one `console.error` from `Tugboat.start` and capture does
  not start; every other call is a no-op. `<Tugboat.Sensitive>`, `<Tugboat.ListItem>` and
  `Tugboat.CellRenderer` render a plain `View` with their props (`style`, `testID`, `onLayout`), so the app's UI is not broken (before, the native view failed
  silently with `Could not find generated setter` and the screen rendered wrongly). No legacy support is added.
- Android: React Native's development overlay is no longer masked (BLE-774). A development build (JavaScript
  from Metro) renders a full-screen `DebuggingOverlay` that the "unknown React Native view" rule masked as an
  image, so every captured frame was a uniform dark fill (`mode: "precise"`, no reasons). It affected 0.81 and
  0.88 alike; a build with the JavaScript bundle embedded (a Release build, the mask lab) never has it. Frames
  captured before the first render of a Metro-loaded app are the blank window and are unchanged.
- Android: React Native 0.81 joins the verified minors (`ReactNativeMasks.kt`, `src/maskVersion.ts`): the mask
  lab passes 11 of 11 steps on a Nokia 5.4 (`internal/docs/lab/rn-masks/android-nokia-5-4-rn-0-81/`).
- iOS: React Native 0.81 is on the verified list for masks (BLE-777). On a simulator the mask lab, the text input
  lab, text and image masks and taps pass on 0.81.6, so `<Tugboat.Sensitive>` is masked precisely and the app view is
  no longer masked whole there. With BLE-774 and BLE-778, masks are verified on 0.81 and 0.88 on Android and iOS.
- The fingerprint schema is now `8` (BLE-757). The React Native path grammar ships under schema 8, and the
  data-derived `testID` filter floor is frozen for schema 8. Fingerprint aliases and findings from builds
  with an earlier React Native package (schema 7 paths such as `ViewGroup` tokens) do not carry over; corpora
  are keyed by build and schema, so old and new paths do not mix.
- CI builds an Expo SDK 58 app for the iOS simulator from the packed tarball (BLE-737):
  `npx expo prebuild --platform ios --clean` with the config plugin, `pod install` and `xcodebuild`, with no
  `expo-dev-client`. No native pin change.
- Expo Router with `web.output: "server"` (the default template): a Release build failed while bundling,
  because Expo Router loads the root layout under react-native-web to build its server manifest, where
  `TurboModuleRegistry` is undefined and importing the package threw `Cannot read properties of undefined
  (reading 'get')` (BLE-737). Importing it there now gives no native module, as on any other platform.
- Android and iOS: stopping makes one last, immediate attempt at a `session_end` that only a collector
  `Retry-After` wait (a 429 or 503 on the lifecycle lane) was holding back (BLE-754), as Flutter 0.12.16
  does. Before, a `session_end` still waiting out the `Retry-After` when the host closed was never sent (on
  iOS `stop()` already waits up to 25 seconds, so this matters after repeated 429 or 503 answers). The
  attempt ignores the wait, is not retried, and does not block stopping. No native pin change.
- `networkRoutes` and `networkUnmatchedRoutes` start options (BLE-671, Android and iOS): the route a network
  call is recorded with. `networkRoutes` is a list of path patterns (`['/orders/:id']`): `:name` matches one
  path segment, the first match wins, and the call is recorded with the PATTERN as its route, so an id, an
  email or a token in a path never leaves the device. `networkUnmatchedRoutes` is `'path'` (default, as
  before: the URL path) or `'drop'` (record nothing for a path no pattern matches). Matching runs in native
  code for every request (no JavaScript per request) on the path after the engine's normalisation (dot
  segments resolved, runs of `/` collapsed, unreserved `%` escapes decoded); the query is never read. A
  segment with other `%` escapes matches `:name`, which records a path the engine would otherwise refuse. A
  pattern with a `?`, `#` or `%`, a host or another character a path does not keep as typed is refused with
  one warning (JavaScript names the pattern in the console), and unmatched paths are then not recorded; a
  `networkRoutes` that is not an array of strings and an unknown `networkUnmatchedRoutes` fail closed the
  same way. A trailing `/` on a pattern is ignored when matching and not recorded. Both platforms and `npm test` run the
  same cases (`conformance/network/route_patterns.json`). Capture itself stays native (README, "Network
  capture is native, on purpose"). No native SDK change: `tugboat-android` 0.1.5 and `tugboat-okhttp` 0.1.2.

- `networkErrorBodyDenyUrls` and `networkErrorBodyUrls` start options (BLE-623, Android and iOS): which
  request URLs may keep an error body, with the rules of `tugboat_dio`'s `errorBodyDenyUrls` and
  `errorBodyUrls`, applied by the shared engine. By default every error body is kept (as before). The rules
  are read for every request on both platforms (a later `start` with a tightened list applies), and a value
  that is not an array of strings (or has a non-string entry) keeps no error body at all, with one warning
  (JavaScript and both native sides). Pins
  `tugboat-okhttp` 0.1.2, which must be published to Maven Central first.
- `Tugboat.health()` returns `Promise<{ pending, accepted, dropped }>`, the collector sink's counters
  with the fields and meaning of Flutter's `TugboatSinkHealth` (BLE-678). The totals are native and for
  the whole app process, so they include earlier sessions and survive a new activation or a reload of the
  JavaScript context. It never rejects: zeros where the module is not linked. Android needs
  `tugboat-android` 0.1.5 and iOS the vendored Swift host 0.1.4, which this version pins.

- Scroll facts (BLE-685): checked on Android (Nokia 5.4) and iOS (simulator) for `ScrollView`, `FlatList`
  with and without `Tugboat.CellRenderer`, horizontal lists and nested scrollers. The hosts already
  record them natively; no JavaScript change. Same fingerprints and paths on both OSes (a horizontal
  list is `Scrollable`). README "Scrolls" lists what is not covered (`FlashList` and `SectionList` are untested).
- `<Tugboat.Sensitive>` is a native view of its own class that view flattening never removes, and a
  mask that cannot be placed masks more, never less (BLE-644). New Architecture only (the only one
  React Native 0.82 and later has; 0.81 still allows turning it off). JavaScript sends marks, not rectangles: each mounted `<Tugboat.Sensitive>`
  tells native its id (`expectMask`, `releaseMask`), and native reads the view's rectangles at draw time.
  A mark JavaScript expects but native never created a view for masks the React root view; if no root
  view can be found, the whole frame. A view created and since detached draws nothing.
- Android: React Native's own text, input and image views are classified by type (R8 renames class names);
  a React Native view with no children that is not a plain view (a map, an SVG) is masked at its bounds as
  media; the React root view is masked whole on a React Native version this package is not tested on
  (0.81 and 0.88). Needs `tugboat-android` 0.1.5, which this version pins.
- iOS: the same marks, the same ladder, and the same verified-version rule (needs `Tugboat` 0.1.3). A
  `<Tugboat.Sensitive>` now masks every visible native view below it, not only its own frame: React Native
  children overflow their parent, and an overflowing child was not masked before.
- iOS: React Native content presented outside the root view in the same window (a `<Modal>`, a modally
  presented native-stack screen) is masked whole too while a mark is missing or the React Native version
  is not verified.
- One warning per process, in JavaScript (`start`) and natively, when the React Native version is not
  verified: "React Native X.Y is not verified for Tugboat masks; the app view is masked whole". Verified
  is 0.81 and 0.88; a minor becomes verified when the mask lab passes on it.
- A `<Modal>` or portal rendered inside `<Tugboat.Sensitive>` is not covered by that mark (it is not a
  native descendant): wrap the modal's content in its own `<Tugboat.Sensitive>`.
- `<Tugboat.Sensitive>` never changes identity: it is neither a path segment nor an excluded subtree.
- Navigation (BLE-740): after a session restart (a JavaScript `start`, or a native activation or restart), a
  tab or drawer screen with its own stack that was hidden no longer sends its pushes again when it becomes
  visible (`[X, Y, Y]`). JavaScript now seeds a hidden navigator at the stack it last reported for it,
  the stack its later diff starts from, so the engine and JavaScript agree after any restart. No native,
  engine or Swift change.
- List rows carry their data index (BLE-729). `<FlatList CellRendererComponent={Tugboat.CellRenderer} />`
  (also `VirtualizedList` and `SectionList`), or `<Tugboat.ListItem index={i}>` around a row, puts the
  index on a native view, and the Android and iOS hosts read it into the path as `[item:N]`, so a
  row's controls keep their path and fingerprint when the list scrolls. Opt-in, per list; a list
  without it behaves as before (rows are numbered among the attached ones). FlashList is not covered.
  Needs `tugboat-android` 0.1.5 and `Tugboat` 0.1.3, which this version pins.
- Tab bars and JS headers root at their enclosing route (BLE-738): `Tugboat.screenLayout`, for React
  Navigation's `screenLayout` option, marks each screen container with a `View` whose `nativeID` is
  `tugboat-route:<route key>`; `reportNavigation` carries a route key to route path map; and both
  hosts root a tap at the route of the nearest marker above the hit view, else the focused route.
  Without it, a control outside the focused leaf screen (a tab bar, a JS header) is rooted at the
  focused route and gets a different fingerprint on every tab. The marker is neither a path segment nor a
  kept view, but it scopes ordinals: what is inside a screen does not count toward the ordinals of views
  outside it, so an unnamed tab bar button keeps one fingerprint on every tab. Set `screenLayout` on
  every navigator down to the innermost: on the outer one only, every control in every tab is rooted at
  the outer route. An app that does not set `screenLayout` is unchanged. Needs
  `tugboat-android` 0.1.5 and the vendored Swift host (0.1.4, not on CocoaPods trunk). The native
  module's `reportNavigation` takes a fourth argument, `routePaths` (JavaScript and native ship together).

- Text inputs (BLE-686). A tap on a `TextInput` carries the role token `TextInput` and the anchor fields of
  other controls, and `captureFocusChanges: true` records `focus {kind}` facts, on Android and iOS, from the
  native view with no JavaScript. Typed text is in no fact, and every text input, `secureTextEntry` included,
  is masked in the captured frame. This release checked it on Android and the iOS Simulator and added
  tests; no host code changed.

- Android and iOS: a tap, swipe or scroll right after a navigation keeps its position (BLE-743). The
  navigation fact reaches the engine within about 150 ms, but the screen's `route_change` is published
  `transitionMs` plus the settle delay (about 1.1 to 1.2 s) later, by design and as on Flutter and native.
  A gesture in that window used to have no position and no `beforeFrame`. It now has `payload.position`
  (and `endPosition`, `delta`) from the capture boundary, and still no `beforeFrame`: the SDK has no
  picture of the new screen from before the gesture, and the position is drawn on the gesture's
  `afterFrame` or the screen's `route_change` frame. A gesture 1.8 s after navigation is unchanged.
  Needs `tugboat-android` 0.1.5 and iOS the vendored Swift host 0.1.4, which this version pins. No
  JavaScript API change.

## 0.0.13

- Navigation (BLE-687): the container state (React Navigation, Expo Router) is diffed in
  JavaScript into `push`, `pop`, `replace` and `remove` per navigator, with the navigator
  and route ids the state already has. A route is named by the path of route names
  without params (`Main/Tabs/Home`); the same string names the route of every tap anchor
  on Android and iOS (`rn:root`, low confidence, before the first route).
- A route that hosts a navigator is named by its focused leaf (`Tabs/Home`), so a pop back
  to it or a switch to a mounted tab names the route taps are anchored at. Navigators off
  the visible chain (a blurred tab, a preloaded one) send nothing until they are visible.
  After a reload, `start` resends the current navigation.
- `overlayKind` is `page` for every route (container state has no screen options); real
  modals and sheets are not told apart yet.
- A navigator that mounts later (a lazy tab, an auth switch) sends `push` for its routes.
- A tab or drawer switch is a `replace` on that navigator.
- Native keeps the seeds and replays them at every session start (activation, restart),
  not only when the container is ready.
- `Tugboat.setScreen` runs on the same model: a new id is a push, a seen id a pop back to
  it, the same id with a new name a `replace`. It no longer needs a resumed activity, and
  a screen name survives an activity recreation (the three Android known gaps).
- Expo Router: the `__root/` prefix is dropped from route names, and the development
  build's dev menu fragment is no longer a screen (Android; iOS has no such fragment).
- Native module: `setScreen` is replaced by `reportNavigation(facts, seeds, focusedRoute)`.
  Needs `tugboat-android` 0.1.4, which this version pins.
- Session engine: a route removal that reveals no new route (the departing route is not the visible
  one, or a route the engine never saw) still drops the routes it names from the navigator's stack,
  with no `route_change`. Before, the next push reported a stale `routeStack` and `stackRevision`,
  and an unknown departing route removed the visible one. BLE-739.
- Android network (BLE-732): `fetch` through Expo's `expo/fetch` is recorded (path only), once,
  along with `fetch`, XHR and axios. Contract change: the SDK installs an `OkHttpClientProvider`
  client factory at process start instead of `NetworkingModule.setCustomClientBuilder`, so an
  app's own custom builder is no longer replaced. Not recorded: image loads (Fresco,
  `expo-image`), the shared `getOkHttpClient()` client, the development server's client and
  `expo-file-system` transfers. With `captureNetwork: false` the clients record nothing and equal
  the defaults, except third-party `createClient()` callers without a context
  (`react-native-worklets`), which get React Native's 10 MB HTTP disk cache (bounded,
  shared directory). Keep rules ship with the package (`consumer-rules.pro`) so the
  client checks hold in minified release builds. An app that sets its own client factory (certificate pinning) replaces ours:
  `start` logs it and falls back to `setCustomClientBuilder`, so React Native's `fetch` and
  XHR are still recorded but `expo/fetch` (Expo's global `fetch`) is not. `EXPO_PUBLIC_USE_RN_FETCH` is no longer needed. iOS
  `expo/fetch` makes its own `URLSession`, which `TugboatHTTPRequestHandler` never sees: BLE-745's finding was a
  source check, and the JavaScript wrapper above now records it on iOS.
- Not yet: a tab bar or JavaScript header is rooted at the focused leaf route, not its
  enclosing route.

## 0.0.12

- iOS: taps resolve from the native view tree with the shared path grammar, as on Android
  (`Pressable#<testID>`, `Scrollable#0/Pressable#1`, `toolkit: "react-native"`), and
  `identity.testIdInPath` is read on iOS. The fingerprints of iOS taps change. A native navigation bar
  button (the back button) is `Host#0/Control#<n>`; a tap on the bar title or on a native view that is
  not a control has no target. A React Native `Pressable` in the bar (a custom `headerLeft` or
  `headerRight`) resolves by the React Native rules, e.g. `Host#0/Pressable#save`.
- Android: a tap's path uses portable role names, the same names iOS will use, in
  place of Android class names: `Pressable#pay` (a view with `testID="pay"`),
  `Pressable#0`, `Pressable#pay/Text#0`. Roles: `View`, `Text`, `Image`, `Scrollable`,
  `TextInput`, `Switch`, `Pressable`, `Node`. Views that are not React Native views keep
  their Android names. Fingerprints of taps on React Native screens change: this is a
  contract change in captured evidence (earlier versions are not supported identity
  sources). The fingerprint schema version is unchanged. A view counts as a React Native
  view when Fabric's mount registry holds it, not by its id.
- Android: the tap's alias is the nearest usable `testID` above the target (never a resource-id
  name); a `Modal`'s paths start with `Window#modal`; a `View` or `Node` (a `WebView`, a map)
  without a `testID` is not a path segment (and, unless clickable, not a tap target); the scene inventory follows the same rule; a native view inside a `Text`,
  `Image`, `TextInput`, `Switch` or `ScrollView` is part of it.
- `identity.testIdInPath` on `Tugboat.start` (default true). False: no `testID` enters a
  path or gives the tap an alias; every segment is `Role#<ordinal>`. Android and iOS.
- A `testID` that looks built from data (`item-8841`, a UUID, an email, an all-digit value,
  sixteen or more hex digits in a row, or longer than 64 UTF-8 bytes) is no longer used as a path name or tag, on Android.
- Needs `tugboat-android` 0.1.3, which this version pins.

## 0.0.11

- iOS: the package compiles the Swift host, the session engine, the capture runtime
  and the privacy manifest itself (`ios/vendor/`, generated at pack time). It no
  longer depends on the `Tugboat` pod, so installing needs no CocoaPods trunk entry
  (trunk is read-only from December 2, 2026). Do not mix the package with the trunk
  `Tugboat`, `TugboatSessionEngine` or `TugboatCaptureRuntime` pods in one app:
  duplicate symbols.

## 0.0.10

- Expo: the package ships a config plugin. List `"@tugboat-ai/react-native"` in
  `plugins` (a development build; Expo Go cannot load native modules). It checks that
  the New Architecture is on and fails `expo prebuild` with a clear message if it is
  not; no native files are edited, because autolinking and the library's own
  manifest already cover Android. `expo` is an optional peer dependency.
- README: an Expo section; the native SDKs are published, so the "unpublished" notes
  and the iOS local-pods instructions are replaced by a short "Building against the
  in-repo SDKs" section for contributors.

## 0.0.9

- Reload: when the JavaScript context is recreated (a reload) and `Tugboat.start`
  runs again, the session this package started ends and a new one begins. A
  repeated `start` in the same context (Fast Refresh, a StrictMode double effect,
  two call sites) is still ignored. Needs `tugboat-android` 0.1.1 and the `Tugboat`
  pod 0.1.1, which this version pins.
- Android: a `start` after the first screen is up adopts that screen.

## 0.0.8

- Renamed to `@tugboat-ai/react-native` (was `@tugboat/react-native`), the name it
  is published under on npm. Import from the new name; the API is unchanged.
- The package can be published: it is no longer `private`, and it ships its
  license (AGPL-3.0-only) and this changelog. Releases come from the tag
  `react-native-v<version>` (see `docs/releases/process.md`).

## 0.0.7

- Android and iOS: collector requests send `X-Sdk-Version` = this package's version
  (they sent the native host's, `0.1.0`), as Flutter sends its package version.
  The native hosts take it through the new optional `TugboatConfig.sdkVersion`.
- Android: a drag that starts while a list is still flinging is a `scroll` with that
  list as target (it was a target-less `swipe`), and an edge hit after a fling
  carries `overscrollCount`, as in Flutter. The fix is in `tugboat-android`.

## 0.0.6

- Android: a drag on a `ScrollView`, `FlatList`, carousel or pager is recorded as
  a `scroll` with the list's anchor, as in Flutter (it was a target-less `swipe`
  for lists on screens opened after startup). The fix is in `tugboat-android`;
  the JavaScript API and this package's sources are unchanged.

- iOS: remote `<Image>` downloads are no longer recorded as `network_call`
  (Flutter and Android record nothing for image loads). The HTTP handler skips
  requests React Native's image loader tags (`trackingName` `RCTImageLoader`), so
  they go to React Native's default handler unrecorded. A `fetch` or
  `XMLHttpRequest` of an image URL is still recorded; it is told apart by the
  tag, not by the response's content type. The JavaScript API and the Android
  library are unchanged.

## 0.0.5

- iOS event shape, to match Android and Flutter: a launch while the app is active
  records `app_foregrounded`; a 4xx/5xx response with no body records an empty
  `errorResponseBody` (as Android and Dio); a named view's anchor carries
  `actions` and `enabled`. The JavaScript API and the Android library are
  unchanged.

## 0.0.4

- iOS support. The same `NativeTugboat` spec is implemented over the Swift host
  (`platforms/apple`): `start`, `activate`, `deactivate`, `stop`, `setUserId`,
  `setTraits`, `setScreen`. `<Tugboat.Sensitive>` is a Fabric view that the host
  masks with its whole subtree. `fetch` and `XMLHttpRequest` are recorded through
  a request handler built on `Tugboat.instrumentedSession` (URL path as route,
  once per call). A `testID` is the view's `accessibilityIdentifier`: a named
  view is a tap target, its name the anchor's tag and alias. React Native's text
  and image views are masked whole. JavaScript names every screen: no view
  controller is a route, and the first screen named is the session's initial route
  (`session_start`, with a frame of its own), as on Android and in Flutter.
- The Swift host comes in as local pods (`TugboatSessionEngine`,
  `TugboatCaptureRuntime`, `Tugboat`, from the repository root); see the README.
- Needs the seams added to the Swift host in this tree
  (`TugboatAdapters.setScreen`, `setViewNameProvider`, `setViewRoleClassifier`,
  `markSensitive`).
- Android is unchanged.

## 0.0.3

- Anchors match Flutter (needs the `tugboat-android` of this tree): a `Switch` reports role
  `switch`, a text field reports actions `["input"]`, and a `testID` containing `%`, `#` or `/` is
  percent-escaped in the canonical path.
- `ScrollView` and `FlatList` report an overscroll when dragged past an edge, as in Flutter (needs the `tugboat-android` of this tree).
- Taps carry `routeKey`, as in the Flutter SDK (needs the `tugboat-android` of this tree).
- One initial route: the activity is no longer a route of its own, so the first
  route is the first screen named by `setScreen` / `trackNavigation`, reported as
  the session's initial route (`session_start`, with a frame of that screen), as
  in Flutter (it was the activity, then that screen). An app that never names a
  screen reports no routes.

## 0.0.2

- Early start: a content provider installs activity observation before the first
  activity, so frames and `session_start` begin at cold launch.
- `Tugboat.setScreen(name, instanceId?)` and `Tugboat.trackNavigation(navigationRef)`:
  one `route_change` per navigation, named by the focused route path.
- `testID` is the view's tag and fingerprint name; `react-native-screens`
  fragments produce no routes of their own.

## 0.0.1

- First Android-only build: start, activate, `Sensitive`, network capture.
