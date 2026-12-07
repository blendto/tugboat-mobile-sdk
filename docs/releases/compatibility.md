# Artifact compatibility

## At a glance (2026-11-29)

Each SDK's version against the engine it compiles in, the runtime it uses, the
collector contract and the minimum OS. **Unreleased** means on `main` with no
tag and not on its registry yet: it ships with the next tag. Registries were
checked on 2026-11-29 (npm, Maven Central, pub.dev, git tags). The per-release
history is the table below.

| SDK | Published | On `main` | Session engine | Capture runtime | Minimum OS and toolchain |
| --- | --- | --- | --- | --- | --- |
| Flutter `tugboat` (pub.dev) | 0.12.15 | 0.12.22 | None: the Dart pipeline, not the C++ engine | Android `capture-runtime` 0.1.0, Apple `TugboatCaptureRuntime` 0.2.0 | Android `minSdk` 21, iOS 15; Flutter 3.35.0, Dart 3.9.2 |
| Android `tugboat-android` (Maven Central) | 0.1.6 | 0.1.7 (**unreleased**) | Compiled in from `core/session-engine`: 0.1.2 on `main` (**unreleased**) | `capture-runtime` 0.3.1 | `minSdk` 24 |
| Android `tugboat-okhttp` (Maven Central) | 0.1.1 | 0.1.2 (**unreleased**) | None | Needs `tugboat-android` | `minSdk` 24; OkHttp 3.14.9 or later |
| Apple `Tugboat` (CocoaPods trunk) | 0.1.3 (the last trunk version) | 0.1.4 (**unreleased**) | 0.1.2 on `main` (**unreleased**); trunk `TugboatSessionEngine` 0.1.1 is the last | `TugboatCaptureRuntime` 0.2.0 | iOS 15 |
| `@tugboat-ai/react-native` (npm) | 0.0.11 | 0.0.16 (**unreleased**; 0.0.12 to 0.0.15 were never published) | Compiled in: see the React Native rows below | See the React Native rows below | React Native 0.81 or later, New Architecture only (0.0.11 needs 0.88); Android `minSdk` 24; iOS 15.1; Expo SDK 54 or later (0.0.11: 58) |

**Collector.** Every SDK sends the wire contract in
[collector.md](../integration/collector.md) (frames are schema-v10 records).
No minimum collector version is declared for any SDK: the contract changes
only as the rows below say, and a contract change is called out in the row.

| Adapter | Adapter version | Native runtime |
| --- | --- | --- |
| Flutter `tugboat` | 0.12.22 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.2.0`, `tugboat_dio` 0.12.22, and `tugboat_http` 0.12.22. `captureResultFrames` (off by default, BLE-782): a network call a tap caused waits for one frame with trigger `result`, and carries `relatedEventId` and `afterFrame`. Contract change only when turned on (a new frame trigger value, new `network_call` envelope fields); the collector must accept them first. No fingerprint or route key change. |
| Flutter `tugboat` | 0.12.21 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.2.0`, `tugboat_dio` 0.12.21, and `tugboat_http` 0.12.21. The iOS plugin pins the 0.2.0 pod from CocoaPods trunk (was 0.1.1). No capture contract, fingerprint or route key change. |
| Flutter `tugboat` | 0.12.20 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.20, and `tugboat_http` 0.12.20. `wrapApp` applies a walk's launch inputs (scene inventory, action context, a local collector URL) itself in debug and profile builds; release builds never read them. No capture contract, fingerprint or route key change. |
| Flutter `tugboat` | 0.12.19 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.19, and `tugboat_http` 0.12.19. A tap, swipe, pan, zoom or scroll inside the route-settle window (right after a navigation, before the new route's capture lands) keeps `payload.position` (and `endPosition`, `delta`), taken from the capture boundary; `beforeFrame` stays absent. A contract change in captured evidence. No fingerprint or route key change. |
| Flutter `tugboat` | 0.12.18 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.18, and `tugboat_http` 0.12.18. The collector sink honours `Retry-After` on 429 and 503 per delivery lane. Contract change: sink behaviour. |
| Flutter `tugboat` | 0.12.17 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.17, and `tugboat_http` 0.12.17. Exploration builds record `codeChain` (BLE-761) only in exploration mode (`emitSceneInventory`) with widget creation tracking and `--dart-define=TUGBOAT_CODE_ROOT=<app lib/>/`: tap anchors and scene inventory entries carry the app-code creation locations of the control and its ancestors. Release builds never record it (the SDK checks release mode and Flutter does not track widget creation there); never fingerprint, hash or de-duplication input. No fingerprint, alias or route key change. |
| Flutter `tugboat` | 0.12.16 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.16, and `tugboat_http` 0.12.16. The fingerprint schema is `8` (BLE-757), shared by every toolkit for the React Native path grammar; events and the collector record carry `fingerprintSchemaVersion: 8`. No Flutter fingerprint, alias or route key change. |
| Flutter `tugboat` | 0.12.15 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.15, and `tugboat_http` 0.12.15. A `TugboatHttpClient` wrapped in another records each call once. No capture contract change. |
| Flutter `tugboat` | 0.12.14 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.14, and `tugboat_http` 0.12.14. Tap anchors: a switch, checkbox or radio (and their list tiles) reports its own role, not `button`. `overscrollCount` counts edge hits, not overscroll updates. An anchor (and scene inventory entry) on a scrollable carries `enabled: true`. A drag that moves no scrollable and hits no edge is a `swipe`, not a `scroll`. A route removal that reveals no new route drops the removed routes from `routeStack`, and a removal of a route that is not the visible one is not a route change. A contract change in captured evidence. No fingerprint or route key change. |
| Flutter `tugboat` | 0.12.10 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.10, and `tugboat_http` 0.12.10. `Navigator.popUntil` is one `route_pop` that keeps the causing tap, with `fromRoute` the screen that was on top (it was one pop per route, without the cause). A contract change in captured evidence. |
| Flutter `tugboat` | 0.12.9 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.9, and `tugboat_http` 0.12.9. Tap anchors: `actions` are the tapped element's own (no `scroll` from a scrollable parent; none when disabled), and a text field reports role `textField`. No fingerprint or route key change; with scene inventory on, the inventory emitted at a tap no longer lists a disabled control in a scroll view, so its hash differs. |
| Flutter `tugboat` | 0.12.8 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.8, and `tugboat_http` 0.12.8. Privacy fix: screenshot masks now cover text, images (every `Icon` glyph is text, so icons are masked, except an `IconButton` icon at `allTextExceptActionable`) and `TugboatSensitive` under `ExcludeSemantics`, behind modal routes and under `TugboatInternal`, which earlier versions sent unmasked; a mask that cannot be computed fails the capture. No fingerprint, route key or inventory hash change. |
| Flutter `tugboat` | 0.12.7 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.7, and `tugboat_http` 0.12.7. A failing sink `start()` / `dispose()` future or a throwing sink factory no longer raises an uncaught error in the host app; a throwing factory is skipped and capture still starts. No fingerprint, route key or inventory hash change. |
| Flutter `tugboat` | 0.12.6 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.6, and `tugboat_http` 0.12.6. Adds the `.tugboatTag` / `.tugboatSensitive` / `.tugboatSubView` marker extensions and an opt-in `accessibility` identifier on tags; the Android plugin also compiles against newer runtimes; no default behaviour, fingerprint, route key or inventory hash change. |
| Flutter `tugboat` | 0.12.5 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, `tugboat_dio` 0.12.5, and `tugboat_http` 0.12.5 (now lockstep with `tugboat`; previously 0.1.0). iOS `session_start` `device.model` is the hardware identifier (`iPhone17,1`) instead of `iPhone`; Android unchanged; no fingerprint, route key or inventory hash change. |
| Flutter `tugboat` | 0.12.4 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, and `tugboat_dio` 0.12.4. Production `tap` interactions carry `routeKey`, the route key their fingerprint was hashed under; no fingerprint, route key or inventory hash change. |
| Flutter `tugboat` | 0.12.3 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, and `tugboat_dio` 0.12.3. Session and event IDs are `session-<UUIDv4>` / `event-<UUIDv4>` instead of epoch-microsecond and counter IDs (consumers must treat IDs as opaque); frame uploads add `frameMetadata.triggeredAt`; no fingerprint, route key or inventory hash change. |
| Flutter `tugboat` | 0.12.2 | Android `capture-runtime` `0.1.0`, Apple `TugboatCaptureRuntime` `0.1.1`, and `tugboat_dio` 0.12.2. Documentation release. |
| Flutter `tugboat` | 0.12.0 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; exploration scene inventories no longer carry `loading` or per-element `placeholder`, and the `TugboatLoading` marker is removed (breaking for hosts that used it); the settled re-sample no longer treats placeholder to loaded as new; no fingerprint, route key or inventory hash change; `tugboat_dio` 0.12.0 is a compatibility release. |
| Flutter `tugboat` | 0.11.6 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; opt-in `capturePressDuration` (default off) adds `payload.pressDurationMs` to tap interactions; the gesture stays `tap`; `tugboat_dio` 0.11.6 is a compatibility release. |
| Flutter `tugboat` | 0.11.5 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; identity contract change: `session_start` sends `appInfo.installationId`, an SDK-minted UUID persisted on first launch (seeded from `identifierForVendor` on iOS) unless the host passes its own; `fromPlatform` and `loadAppInfo` take an optional `installationId`; new dependency `path_provider`; `tugboat_dio` 0.11.5 is a compatibility release. Minimum SDKs unchanged (Flutter 3.35.0, Dart 3.9.2). |
| Flutter `tugboat` | 0.11.4 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; a navigating tap on a button's padding resolves to the button's `GestureDetector` (the glyph tap's and scene inventory's layer) instead of its `InkWell`; pointer-down path only; `tugboat_dio` 0.11.4 is a compatibility release. |
| Flutter `tugboat` | 0.11.3 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; no `tugboat` runtime change. `tugboat_dio` 0.11.3 adds opt-in `errorBodyDenyUrls` and `errorBodyUrls` to choose which request URLs may keep an HTTP error response body (matched on host and path only); the default still retains every error body. |
| Flutter `tugboat` | 0.11.2 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; `health.sinks` `pending` and `dropped` count the collector sink's queued, in-flight and discarded events and frames, including backlog cleared by a new session or dispose, as process-wide totals across activations (they read 0 before); collector lifecycle and diagnostic `atMs` come from a monotonic clock on the event `atMs` time base, not wall-clock differences. |
| Flutter `tugboat` | 0.11.1 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; collector flushes queue a follow-up pass, time out session and event posts, interleave frames with event batches, keep referenced frames under a byte-bounded queue, and report `collector_request` / `collector_flush` diagnostics. |
| Flutter `tugboat` | 0.11.0 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; exploration taps carry `fingerprintSource` and `routeKey` next to `fingerprintConfidence`; scene inventories and exploration taps carry `surface` (`kind`, optional `widgetClass`); scene inventories carry `viewport`, `scroll` and per-element `visibleFraction` (logical pixels, documented reference frame); the SDK's capture root is no longer read as a tag; a tap on a control outside the navigator keeps its origin fingerprint; the exploration WebSocket (`explorationCollectorUrl`, `TugboatExplorationTransport`) is removed, so the HTTP collector is the only built-in destination. |
| Flutter `tugboat` | 0.10.11 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; a tap whose handler navigates keeps its `targetAnchor` (resolved from the pointer-down hit path when the pointer-up hit test is absorbed). |
| Flutter `tugboat` | 0.10.10 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; seeds the visible navigator route at session start via one `route_change` with `navigation: session_start` before the initial capture. |
| Flutter `tugboat` | 0.10.9 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; isolates rejected frame batches and reports bounded collector upload diagnostics. |
| Flutter `tugboat` | 0.10.8 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; dHash coalescing respects visible-structure changes and keeps its baseline; opt-in `focus_changed` / `system_input` evidence. |
| Flutter `tugboat` | 0.10.7 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; API error `network_call` events carry a bounded `errorResponseBody` (4 KiB cap). |
| Flutter `tugboat` | 0.10.6 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; collector frame uploads include `frameMetadata` for `raw_frames` ingestion. |
| Flutter `tugboat` | 0.10.5 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; iOS launch inputs also accepted from launch arguments (environment wins). |
| Flutter `tugboat` | 0.10.4 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; canonical `interaction` events include `targetAnchor.canonicalPath` on collector payloads. |
| Flutter `tugboat` | 0.10.3 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; non-secret automation run correlation id on the launch plumbing. |
| Flutter `tugboat` | 0.10.2 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; HTTP error `network_call` mapping; opt-in collector HTTP proof logging. |
| Flutter `tugboat` | 0.10.1 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; session lifecycle posts include `atMs`. |
| Flutter `tugboat` | 0.10.0 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; Device Farm launch inputs owned by the SDK; `hidden` + `paused` coalesce into one `app_backgrounded`. |
| Flutter `tugboat` | 0.9.0 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; mode-free capture API with additive evidence capabilities. |
| Flutter `tugboat` | 0.8.17 | Android `capture-runtime` `0.1.0`; Apple `TugboatCaptureRuntime` `0.1.1`; blank iOS engine captures retry with explicit hierarchy coverage. |
| Android `tugboat-android` | 0.1.0 | Published on Maven Central as `com.gettugboat.sdk:tugboat-android:0.1.0`. Native Android SDK on the session engine, with Android `capture-runtime` `0.3.1`. Includes coded events (`Tugboat.eventHook`) and manual `network_call` evidence (`Tugboat.beginNetworkCall`), with the same payload as Flutter, bounded in the engine. |
| Android `tugboat-okhttp` | 0.1.0 | Published on Maven Central as `com.gettugboat.sdk:tugboat-okhttp:0.1.0`. OkHttp interceptor for `network_call` evidence; needs `tugboat-android` 0.1.0 and OkHttp 3.14.9 or later (`compileOnly`). |
| Apple `Tugboat` (CocoaPods) | 0.1.3 | **Last CocoaPods trunk version.** Pins `TugboatSessionEngine` `0.1.1` and `TugboatCaptureRuntime` `0.2.0`. Includes the 0.1.1 changes (already on trunk) and the never-published 0.1.2 changes: `restart()`, the settled re-sample, the React Native adapter SPI (identity, navigation, mask classifier) and the engine's route-removal fix. A contract change in captured evidence for React Native apps on iOS; native SwiftUI apps keep their fingerprints and route keys. |
| Apple `TugboatSessionEngine` (CocoaPods) | 0.1.1 | **Last CocoaPods trunk version.** Press duration behind `capabilities.pressDuration`, `network_call` stamped at its finish with Dart's method upper-casing, and the route-removal fix. See `core/session-engine/CHANGELOG.md`. |
| Apple `Tugboat` (SwiftPM) | 0.1.0 | Published on CocoaPods trunk as `Tugboat` 0.1.0 (the SwiftPM product is unverified, BLE-639). Native SwiftUI SDK on the session engine, with Apple `TugboatCaptureRuntime` `0.2.0`. Includes coded events, manual `network_call` evidence, an opt-in instrumented `URLSession`, and the `async` `Tugboat.data(for:)` helper (no swizzling). |
| Apple `TugboatAlamofire` (SwiftPM) | 0.1.0 | Not published (SwiftPM only, no podspec; no release tag). Alamofire `EventMonitor` for `network_call` evidence; its own package, needing `Tugboat` 0.1.0 and Alamofire 5.9.0 or later. |
| Apple `TugboatCaptureRuntime` | 0.2.0 | Published on CocoaPods trunk as `TugboatCaptureRuntime` 0.2.0. Additive `capture(view:request:maskSupplier:onComplete:)`: masks computed on the main thread immediately before each draw (`MaskSnapshot`); `CaptureRequest.lastStructureSignature` and `pixelsPerPoint`, `CaptureTimings.maskComputeMicros`, `CaptureResult.maskSnapshot`. No new `CaptureStatus` or `CaptureCoverage` cases. |
| Apple `TugboatCaptureRuntime` | 0.1.1 | Rejects transparent and near-white captures and validates explicit view-hierarchy capture before encoding. |
| Flutter `tugboat` | 0.8.16 | Same hosted runtimes as 0.8.15. iOS plugin looks up `registrar.viewController` at runtime so Flutter 3.35 hosts compile. |
| Flutter `tugboat` | 0.8.15 | Android `com.gettugboat.sdk:capture-runtime:0.1.0` from Maven Central. Apple `TugboatCaptureRuntime` `0.1.0` from CocoaPods trunk. Plugin iOS floor 15. |
| Flutter `tugboat` | 0.8.14 | Android `com.gettugboat.sdk:capture-runtime:0.1.0` from Maven Central. Apple `TugboatCaptureRuntime` 0.1.x compiled from monorepo sources (unpublished CocoaPod is not required). Plugin iOS floor 12; native capture still reports unsupported below iOS 15. |
| Flutter `tugboat` | 0.8.13 | Android `capture-runtime` 0.1.x compiled from monorepo sources (hosted Maven is not required). Apple `TugboatCaptureRuntime` 0.1.x compiled from monorepo sources (unpublished CocoaPod is not required). Plugin iOS floor 12; native capture still reports unsupported below iOS 15. |
| Flutter `tugboat` | 0.8.12 | none (Flutter `flutterRepaintBoundary` only; session identity stamp patch) |
| Apple `TugboatCaptureRuntime` | 0.1.0 | CocoaPods trunk / SwiftPM git tag; iOS 15 live Flutter-layer CPU path |
| `@tugboat-ai/react-native` | 0.0.16 | **Unreleased** (npm has 0.0.11). Pins Android `tugboat-android` `0.1.7` (**not on Maven Central yet**: publish it before the npm release, or an app cannot resolve it) and `tugboat-okhttp` `0.1.2` with Android `capture-runtime` `0.3.1`. iOS compiles the Swift host `0.1.4` and the session engine `0.1.2` from the package (both **unreleased**), and `TugboatCaptureRuntime` `0.2.0` (published on CocoaPods trunk); no CocoaPods dependency. React Native 0.81 or later (Expo SDK 54 or later), Android `minSdk` 24, iOS 15.1. `networkRoutes`, error-body URL rules, `health()`, `<Tugboat.CellRenderer>`, `Tugboat.screenLayout` and native masks are new in 0.0.12 to 0.0.16; `maskLevel` (`allText`, `sensitiveInputsOnly`) is new in 0.0.15 on Android and iOS; `captureResultFrames` (off by default, BLE-782) is new in 0.0.17 on Android and iOS. |
| `@tugboat-ai/react-native` | 0.0.11 | **Published** on npm (2026-11-29, tag `react-native-v0.0.11`). Pins Android `tugboat-android` `0.1.1` and `tugboat-okhttp` `0.1.0` (Maven Central). iOS compiles the Swift host `0.1.1`, the session engine `0.1.0` line and `TugboatCaptureRuntime` `0.2.0` from the package (no CocoaPods dependency). React Native 0.88 or later, Android `minSdk` 24, iOS 15.1. |
| `@tugboat-ai/react-native` | 0.0.8 | Published on npm as `@tugboat-ai/react-native` 0.0.8. Pins Android `tugboat-android` and `tugboat-okhttp` `0.1.0` (Maven Central) and Apple `Tugboat` `0.1.0` (CocoaPods trunk). |

The native SDKs, Android `tugboat-android` (Maven Central) and Apple `Tugboat` (CocoaPods trunk), both 0.1.0, follow
Flutter's activation contract (`enabled` default false, `activate`/`deactivate`).

Flutter `0.8.16` compiles on Flutter 3.35 and consumes Android
`capture-runtime` `0.1.0` from Maven Central and Apple
`TugboatCaptureRuntime` `0.1.0` from CocoaPods. Native capture stays
opt-in. The first native-default adapter is still planned as Flutter `0.9.0`.

Android `capture-runtime` `0.3.1` is on Maven Central (0.2.0 was never
published). It adds window capture (`windowComposite`),
`CaptureStatus.SecureWindow`, and masks supplied on the main thread at copy
time (`WindowMaskSupplier`) for native Android hosts. `0.3.1` also makes
`CaptureRuntime.dispose()` answer queued captures with `Disposed` (no API
change). Only the native SDK (`tugboat-android`) consumes it;
Flutter `tugboat` still pins `0.1.0`.

CocoaPods trunk turns read-only on 2 December 2026, so `Tugboat` 0.1.3 and
`TugboatSessionEngine` 0.1.1 are the last versions of those pods on trunk (the last
`TugboatCaptureRuntime` on trunk stays 0.2.0). React Native uses the copy of the Apple host
and engine vendored in its npm package, not CocoaPods. SwiftPM distribution is BLE-639.

Apple `TugboatCaptureRuntime` `0.2.0` is on CocoaPods trunk. It adds a mask
supplier that runs in the same main-thread turn as the draw, for the native
SwiftUI SDK (`Tugboat`), which is its only consumer. Flutter
`tugboat` still pins `0.1.1` and keeps the request-mask path unchanged.

CI requires this table to change whenever Flutter adapter source or the
public Android/C ABI or Apple Swift surface changes
(`tool/ci/check-version-policy.sh`).
