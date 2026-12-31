# Capture and fingerprint architecture

Status: current implementation audit (2026-07-26)
Scope: `sdks/flutter/packages/tugboat` in this repository

This document describes what the Flutter SDK implements today. It deliberately
does not specify the internals of the CLI, collector, dashboard, or Atlas
services. Those systems consume the contracts described here, but their own
repositories remain authoritative for ingestion and enrichment behavior.

## Goals and invariants

The SDK captures evidence that can be joined to an app graph without retaining
arbitrary visible text as structural identity.

- State and target identity are deterministic within one build and fingerprint
  schema version.
- Optional evidence capabilities use the same fingerprint algorithm.
- Locale is emitted as session and event evidence but never enters identity.
- Developer tags strengthen matching but are optional.
- Screenshots remain visual evidence and are masked before leaving the app.
- Capture failures and sink failures must not interrupt the host app.
- Disabled lifecycle configuration returns the host child unchanged.

Cross-build stability is not promised. Consumers should namespace identity by
build metadata and `fingerprintSchemaVersion`; remapping identities across app
builds is downstream work.

Capture occurrence IDs are opaque strings. Each new session uses
`session-<UUIDv4>` and each controller event uses `event-<UUIDv4>`, with
lowercase canonical UUIDs generated independently on the device. Collector
diagnostics use their component prefix and a UUIDv4. Older SDKs used
`session-<epoch microseconds>` and `event-<counter>`. The native Android and
Swift SDKs send the UUID form too (the shared session engine derives it from
host-supplied entropy; `conformance/capture_id_vectors.json` pins the format
for the engine and Dart). Preserve either shape
verbatim when joining related events. Use `startedAt`, `atMs` and
`triggeredAt` for timing. Capture IDs never enter a fingerprint.

## Current architecture

```text
NavigatorObserver + global/local pointer input + scroll notifications
                              |
                              v
                 TugboatReplayController
                    |        |        |
                    |        |        +-- viewport semantic session
                    |        +----------- masked screenshot capturer
                    +-------------------- structural anchor resolver
                              |
                        in-memory session
                              |
                    sink hub (failure-isolated)
                              |
                        HTTP collector
```

`TugboatReplay.wrapApp` installs the controller, repaint boundary, input
capture, scroll listener, and lifecycle observer only when capture is enabled.
`TugboatReplay.navigatorObserver` supplies route changes and navigator context.
Both are needed for complete capture.

### Lifecycle and capabilities

`TugboatReplayConfig.enabled` controls the capture lifecycle. Scene inventory,
semantic-map, diagnostic, and action-context evidence use separate additive
capabilities. All optional capabilities are false by default. The default
screenshot mask is always `allTextAndMedia`.

`TugboatReplay.disabled = true` is a global kill switch. It deactivates the
current controller and keeps future calls to `wrapApp` inert. Runtime
`activate(activationRequestId:)` notifies the mounted gate without
requiring a host rebuild. `deactivate()` tears capture down through the same
gate. Pause/hidden flush pending delivery; detach ends the session once.

A capture session lasts one wrapper lifetime. Only `detached`, wrapper
disposal, or deactivation ends it. Backgrounding (`paused` or `hidden`) does
not end the session: it cancels in-flight capture work (a route or tap capture
that has not settled is dropped), flushes pending delivery, and suspends
capture until `resumed`, which forces a `lifecycle` frame capture in the same
session. There is no inactivity rollover, by design: time in the
background or idle never starts a new session. The `app_backgrounded` and
`app_foregrounded` events mark the boundaries of background time, so consumers
and backends that measure session duration or engagement should discount the
time between them. Flutter does not reliably deliver `detached`; the
operating system can terminate a backgrounded process without it. Expect long
sessions that span many foreground visits, and sessions that end without
`session_end`. Nothing restarts a session after `detached`: if the wrapper
survives it (for example an Android host that keeps a cached engine across
activity destruction) and the app later resumes, the SDK still records
`app_foregrounded` and the `lifecycle` frame under the ended session, after its
`session_end`. Consumers should not treat `session_end` as the last event of a
session.

The native Android SDK (`tugboat-android`, Maven Central) follows the same
contract: `TugboatConfig.enabled` (default `false`), `Tugboat.activate` /
`deactivate`, and the same four lifecycle states. Its `stop()` is not
`disabled`: it ends the session and forgets the config and any activation
request.

#### Native SDKs: session lifetime and route settle

The native hosts (`tugboat-android` Views and Compose, the Swift `Tugboat`
host) drive the shared session engine (`core/session-engine`), which owns
both rules. They match Flutter, with the differences below.

**Session lifetime.** One session per app lifetime, as above: only `detached`,
`stop()`, `deactivate()` or a replacing `activate` ends a session. Going to
the background (`paused`) cancels in-flight capture work (a route capture that
has not settled is dropped), flushes delivery, and suspends capture; coming
back (`resumed`) records `app_foregrounded` and a forced `lifecycle` capture
in the same session. There is no inactivity rollover. Pinned by the engine
fixtures `session-lifetime-long-background` (eight hours in the background,
one session) and `navigation-background-drops-route-capture`, and by host
tests that no background and foreground cycle reports `detached`. Deliberate
differences:

- Android has no process-level `detached`: `ProcessLifecycleOwner` never
  reports a destroy, so a session ends only through `stop()`, `deactivate()`,
  a replacing `activate`, or the process dying. iOS reports `detached` from
  `willTerminate`, which the system often does not deliver; expect sessions
  without `session_end` there too.
- `ProcessLifecycleOwner` debounces pause and stop by 700 ms, so a rotation
  or an activity switch is not a background; Flutter's `paused` and `hidden`
  have no such delay. Native has no `hidden` state: `paused` maps to
  `app_backgrounded`.
- The engine drops events after `session_end` (change C9), so an `app_foregrounded` or
  `lifecycle` frame after a `detached` is not recorded on native. Flutter
  records them under the ended session (above) until it adopts the engine.

**Route settle.** The engine decides when a route capture is due:
`transitionMs` plus `settleDelay` after the navigation fact, backgrounding
before then drops it, and a later navigation supersedes it (fixtures
`navigation-*`). Flutter then also holds the capture until no animation of the
changed routes runs, plus two quiet frames. Android does the same with what
it can see, in the capture coordinator: if a running animation is found when
the capture is due (a legacy `Animation` or `LayoutTransition`, the same check
as the mask walk's motion check, `AnimationProbe`), it waits until two
consecutive frames find none, and is then captured. Nothing moving: captured
at once. Other capture triggers never wait. Pinned by `CaptureCoordinatorTest`.
Deliberate differences:

- **iOS does not yet wait for route animations (deliberate gap, follow-up
  issue).** A first version (a Core Animation probe over every visible view and
  layer, holding the route capture in the Swift `CaptureCoordinator`) was
  withheld. Review findings: the probe is broader than the mask walk, and
  animations that never end hold the capture for the whole bound (a focused
  text field's caret, a SwiftUI `ProgressView`, a `UIActivityIndicatorView`,
  the iOS 26/27 `TabView` tab bar with `duration = inf`), so the frame is
  stale and `route_change` is published late or lost, for no gain. A full scan
  of a static tree (2,041 views, 8,041 layers) costs about 51 ms per call
  (debug simulator), too much to poll every frame. A later version must follow
  the mask walk's own traversal, count only animations with a finite end, wait
  about 1 s at most, and poll at a low rate. Until then an iOS route capture
  is taken at the engine's due time (`transitionMs` 350 for a SwiftUI screen
  change, plus `settleDelay`), and a window still moving is masked whole by the
  mask walk (`animating`).
- `transitionMs` is what the host can read: 0 on Android (the platform
  exposes no transition duration without reading window animation resources),
  350 for a SwiftUI screen change on iOS, 0 for the first screen. Flutter reads
  the route's `transitionDuration`. On Android a slower transition is caught by
  the animation wait, not by the due time.
- The Android wait is bounded by 3 s after the capture is due (Flutter: the
  route barrier timeout, 5 s by default), so the engine's 5 s capture answer
  deadline still counts. A window that never stops animating is captured after
  3 s, and the mask walk then masks the frame whole (`animating`).
- Animators that neither toolkit exposes (Android property animators, Fragment
  and Compose navigation transitions, React Native Reanimated) are not seen:
  they run the engine's due time only.

Identity fields (session schema **v10** and later):

- `activationRequestId` — host request correlation
- `captureSessionId` — SDK-emitted session (`session.id`)
- `collectorSessionId` — HTTP transport ID after accept
- `explorationRunId` — exploration control plane
- `appInfo.installationId` (collector `session_start`) — one id per app
  install: an SDK-minted UUID persisted on first launch (seeded from
  `identifierForVendor` on iOS), or the host's own id when it passes one.
  Sent since 0.11.5; earlier sessions carry none. See
  [collector integration](../integration/collector.md#installation-id).

Cross-build fingerprint equivalence remains outside this repository. The SDK
emits exact build and fingerprint-schema provenance only.

## Session and event model

The controller owns one bounded, in-memory `TugboatSession`. Serialized session
JSON is schema version `10` only. Schema v9 stopped writing `controlValue`,
`controlValueTransition`, or `semanticAnnotation` in event `data`; those fields
are optional historic data in older sessions only. Schema v10 removes
serialized state identity and adds the `interaction` frame trigger.

The session stores:

- frame metadata plus JPEG bytes;
- ordered events;
- optional scroll samples;
- app/platform/viewport metadata;
- activation / capture / collector identity fields;
- a `truncated` flag when configured frame or event limits are exceeded.

Collector and exploration delivery are best-effort. Bounded in-memory queues do
not survive process termination.

The event stream currently includes:

- lifecycle: `session_start`, `session_end`;
- canonical gestures: `interaction` (`gesture`: `tap`, `swipe`, `scroll`,
  `cancelled`) with nested `payload` facts;
- navigation: `route_change`;
- exploration control: `scene_inventory`, `action_window_set`,
  `action_window_cleared`;
- optional semantic evidence: `viewport_semantic_map`,
  `scroll_semantic_snapshot`;
- optional input-context evidence: `focus_changed` and `system_input`;
- performance evidence (Flutter): `frame_timing` and `app_start`;
- unfinished network calls (Flutter): `unfinished_requests`;
- evidence about earlier runs (Flutter): `app_exit` (Android 11 and later) and
  `app_version_changed`.

Events may carry `beforeFrame`, `afterFrame`, `targetAnchor`,
`relatedEventId`, `explorationRunId`, `actionId`, and type-specific `data`.
Schema-v2 production `interaction` and `route_change` collector records are
flat facts-only shapes without inferred interaction results. `interaction`
carries gesture facts under nested `payload` (omitted for `cancelled`).
`payload.position` (and `endPosition` and `delta` for swipe, pan and zoom) is
the pointer point divided by the capture boundary rect, so it does not need a
frame: a gesture inside the route-settle window, before the new route's
`route_change` frame lands, still has its position but no `beforeFrame`. A
viewer draws that position on the `afterFrame` or the route's `route_change`
frame, never on the previous route's frame.
Route transition values live in `route_change` fields, not in a session-level
route dictionary.

A gesture whose down point is inside a `sensitive` region (BLE-688) adds
`redaction: "sensitive"` to the interaction's data, a collector key beside
`gesture`. It has no `targetFingerprint`, no `targetAnchor`, no
`fingerprintConfidence`, no `targetResolutionFailureReason`, and in `payload` no
`position`, `endPosition`, `delta`, `scale`, `startOffset` or `endOffset`; a
scroll whose scrollable is in a region records no scroll anchor and no scroll
samples (a sensitive pointer over an ordinary scrollable keeps them), and the
`route_change` a redacted gesture causes has no `causeTargetFingerprint`. Its
event, time, `gesture`, `route`, `routeKey` and frames stay. A redacted tap's `routeKey` is the one the host sent
with the sensitive pointer fact (the key it computes for the marked region's
node, as for an anchor's `fingerprintParts`), else the visible route name, which
can differ in format from a neighbouring plain tap's key on some SDKs (the table
in the contract lists them). The key is absent
on a plain gesture, so `interactionSchema` does not change. The rule, the test
for "inside" and what remains visible are in
[native capture contracts](../architecture/native-capture-contracts.md#gestures-inside-a-sensitive-region).
The shared engine implements it; the Dart SDK does not send or read
`redaction` yet.

### Capture lifecycle and attribution

`wrapApp` starts a session only after its repaint boundary has a non-zero
viewport. The session begins with `session_start` and an initial capture
request. Pointer-down freezes a compatible pre-interaction frame. Pointer-up
publishes one canonical `interaction` after gesture classification. Its
after-frame is a temporal observation captured after the interaction. A route
frame can satisfy this reference even when the route is not causally attributed
to the interaction. Causal route ownership remains on `route_change`. A capture
that is unavailable, cancelled, or timed out remains absent.

Every live navigation (`route_push`, `route_pop`, `route_replace`, or a visible
`route_remove`) tries to claim one tap as its cause, and its `route_change`
publishes the claim's outcome as `causeOutcome` (session schema 11, BLE-927):
`claimed`, `competing` (more than one tap eligible), `navigator_mismatch` (the
one eligible tap landed in another branch of the navigator tree), `window_expired` (no tap
eligible, but a released tap's claim deadline passed no more than one claim
window before the navigation) or `none`. A `session_start` route_change runs
no claim and has no `causeOutcome`. The rules are in the engine contract
(`core/session-engine/docs/stateful-engine.md`, sections 8.1 and 8.3); Flutter and the
engine publish the same values.

Across nested navigators (BLE-929, BLE-930), a tap claims a change on the
navigator it landed in or on any ancestor of it, never on a descendant or a
sibling. Where it landed, its claim navigator, is the deepest visible
navigator at pointer-down, not the navigator of the last route change: the
walk goes from the root through the route that hosts each nested navigator.
The tap's `route` and before-frame context stay the visible route. Flutter
finds a nested `Navigator`'s host as the route of its parent whose subtree
holds it (`ModalRoute.subtreeContext`, read without adding a dependency), and
skips a navigator whose subtree has tickers off (`TickerMode`): a route
covered by another, or an inactive go_router `StatefulShellRoute` branch,
whose `goBranch` records no route change. A Flutter navigator whose first
routes came before recording still counts once mounted, and the route a pop
lands on becomes its navigator's top when that stack was never seen, so the
walk passes through the root and shell navigators of an app whose session
seeded only the visible stack. React Native sends each nested
navigator's host route key, Android Views the hosting fragment or activity,
and SwiftUI the `.tugboatScreen` around a `.tugboatNavigator`; SwiftUI also
seeds a tab's navigator again when a `TabView` switch shows it with no stack
change.

Frame requests are serialized and use fresh-paint/readback checks before
publishing. Non-interaction requests can coalesce and reuse exact-content or
perceptual frames only within a compatible context. Each completed interaction
uses a separate fresh request and cannot coalesce or reuse either type of
frame. Provenance records capture context without state identity. `paused` and
`hidden` request a delivery
flush after 500 ms; `resumed` cancels that pending flush; `detached`, wrapper
disposal, and deactivation end the session once and initiate sink shutdown.

Input event coordinates (`x`, `y`, and swipe start/delta values) originate as
Flutter global logical-pixel coordinates. The resolver converts a global point
to capture-boundary local coordinates only to hit-test and normalize it against
the viewport; stored coordinates are not capture-boundary-normalized for replay
playback, are neither device pixels nor widget-local, and can therefore produce
fractional overlay drift.

### Focus and system input

Both capabilities are opt-in (`captureFocusChanges`, `captureSystemInput`)
because the collector must accept their event types. Each records one
evidence event and requests one reusable visual observation after
`settleDelay`. The event is published once that observation resolves, with
`afterFrame` naming a frame completed no earlier than the input, or, when a
navigation the input caused suppresses the standalone capture, the route
barrier's frame. Session end, session replacement, and backgrounding publish
waiting events without a frame. Frames keep the `manual` trigger.

- `focus_changed` fires when primary focus moves into, out of, or between
  editable text fields, including keyboard "next" actions and programmatic
  focus that no pointer caused. It carries only `focus` and `previousFocus`
  (`text_input`, `other`, `none`). Focus churn between non-text nodes, such as
  route scopes, is ignored.
- `system_input` carries a closed `input` value. `back` is a system back
  request that reached Flutter as a navigation pop request. It is observed by
  a binding observer that registers when a `TugboatNavigatorObserver` is
  constructed, which normally precedes the app's `WidgetsApp`. The observer
  never claims the request. If it registers later, only back requests the app
  does not handle are seen. Predictive-back transitions that the app claims
  do not produce `back`; their pop is still a `route_change`. Allowlisted
  hardware keys that Flutter receives (`volume_up`, `volume_down`,
  `volume_mute`, `power`, `media_play_pause`, key-down only) are observed
  without consuming them. iOS does not deliver hardware volume buttons to
  Flutter. Character, editing, and navigation keys are never recorded.

### Deep links and shortened text fields

Flutter only, both opt-in. The payload fields are in
[the collector contract](../integration/collector.md#deep-links-and-shortened-text-fields).

`deep_link` (`captureDeepLinks`) records a route or link the platform sends to
Flutter, before the `route_change` it causes. A binding observer sees it without
claiming it, and registers early for the same reason as the system back one
(see above); registered late, it only sees links the app does not handle. A link
that launched the app is Android's initial route. iOS instead pushes it once the
first frame is out, so a link pushed within 2 seconds of the first frame also
counts as `launch`. Launch links are recorded in the process's first session,
right after `session_start`; other links that arrive while no session is running
are not recorded. Links that native code or a plugin such as app_links handles
before Flutter does are not seen.

Only the scheme, host and path are read. A path segment is kept when it reads as
plain words (ASCII letters in `lower`, `Capitalized` or `camelCase`, joined by
`-`, `_` or `.`, at most 40 characters) or is a version such as `v2`. Any other
segment becomes `:id`, as does such a host of a custom scheme. A name made only
of letters (`/u/jane`) still passes, which is why this is opt-in.

`text_field_shortened` (`captureTextShortening`) compares a field's length before
and after each edit. It fires when one edit empties the field, or removes at
least half of its characters and more than one. Deleting a word one key at a time
therefore gives one event, for the last character. A field is watched from the
first time it holds focus until it is unmounted, so a clear button counts. A
keyboard converting composed text into fewer characters does not. The
`targetAnchor` is the one a tap on the field's text gets. Password fields (also
while the password is shown) and fields under `TugboatSensitive` are skipped.

### Frame timing and app start

Flutter only, on by default (`captureFrameTiming`, `captureAppStart`). Both
record measurements; whether a frame or a start was slow is decided
downstream. The payload fields are in
[the collector contract](../integration/collector.md#frame-timing-and-app-start).

`frame_timing` adds up the engine's `FrameTiming`s
(`SchedulerBinding.addTimingsCallback`) in fixed counters. The engine reports
them in batches, about once a second in release builds. A route change
therefore marks a time, and each frame goes to the screen visible when its
build started. That time is the navigation itself, while `route_change.atMs` is
later, when the new screen's capture settled. A window is sent when the app
enters the background, and none on the way back. Frames the engine had not
reported by then count towards the next window, so that window can start before
the time in the background; those missing at session end are lost. Frames built before the session started are not counted. Nothing runs
while no frame is drawn. The SDK's own screenshot work is part of what is
measured.

`app_start` with `kind: cold` ends at the raster end of the app's first frame.
It starts at the process start: `Process.getStartElapsedRealtime()` on Android
7 and later, the kernel's process start time on iOS. When neither is known it
starts at the app's first use of the SDK in Dart
(`TugboatCollectorHost.fromPlatform`, a navigator observer or `wrapApp`), and
`startPoint` says `sdk_init`. A process can start long before the user opens
the app (iOS prewarming, an Android push or service), and `durationMs` then
includes that wait; `sdkInitToFirstFrameMs` does not. The cold start is
recorded in the process's first session, however late the host starts the SDK
(after a splash screen, remote config or login). For that the plugin's Dart
registrant, which Flutter runs before `main()`, notes the timing of the first
frame in every app that includes the SDK, also while capture is off; it leaves
the device only as part of this event. When the host first uses the SDK after
the first frame, `sdkInitToFirstFrameMs` is absent, and nothing is recorded if
the process start is unknown too.

`kind: warm` has two durations. Use `foregroundToFirstFrameMs` for how long the
user waited: it runs from the first lifecycle change out of the background to
the first frame after it. `durationMs` runs from Flutter's `resumed` to the
first frame built after that; the SDK asks for one frame on `resumed`, so there
always is one. When no frame was drawn before `resumed`, both end at the same
frame and differ only in where they start. That was the case on an iPhone 12:
iOS reported `resumed` about 260 ms after the app left the background, when its
foreground animation was over, and the first frame followed 10 to 18 ms later.
When a frame was already drawn before `resumed`, `foregroundToFirstFrameMs` ends
at that one and `durationMs` at a later one. Neither includes the time the OS
took before it told the app. Going back to the background first records nothing.

### Navigator and modal routes

Installing `TugboatReplay.navigatorObserver` is intended to record the standard
Navigator push, pop, replace, and remove callbacks automatically. No
per-navigation SDK call is required. When a session starts, the SDK also emits
one synthetic `route_change` with `navigation: session_start` for the route
already visible on the observed navigator (including nested observers), so
evidence before the first post-start navigation carries the correct route.
Navigator-driven `route_change` values remain `route_push`, `route_replace`,
`route_pop`, and `route_remove`. Dialogs and `showModalBottomSheet`
instances can participate when their routes use that observed Navigator. Nested
navigators require their own observer integration; native/system overlays
remain outside the Flutter Navigator and repaint-boundary surface.

Every visible navigation change advances a route epoch and has a single route
capture barrier after transition settlement. A later visible navigation
supersedes stale work. This is the implemented intended invariant: a delayed
destination capture or tap-settle operation should not attach the prior route's
frame, and an unavailable compatible frame should remain explicitly degraded.

While a transition runs, the current route is already the destination but the
tree still shows the departing route (or the pushed route is not built yet).
So no scene inventory is emitted in that window: a capture request the
transition suppresses (an input observation after system back, a focus change
as a dialog opens) and a scroll inventory (a marquee on the page below) emit
none, and the route capture emits the destination's inventory once the
transition settles. Before, such inventories listed the departing route's
controls under the destination's route key.

"Settles" means the transition has run, not that its duration has passed.
The route capture is due a transition duration after the Navigator callback,
but the animation runs on frames and can lag behind (jank, fake time), and a
covered route goes offstage only in the frame after its cover's animation
ends. So once due, the capture, and the end of the transition window for
every other trigger, goes at once only when no animation of the routes the
change moves runs and no frame is due; otherwise it waits until two frames
have passed with none of them running, bounded by the route barrier timeout.
Before, the `route` inventory of a pushed unnamed page could still include
the page below it, and a `struct:` route key
computed over both pages, which that page's first taps then carried while
every later inventory of the page had another key.

It is not yet a production-accepted guarantee. Production acceptance #13/#14
remains open: rapid/nested modal chains and programmatic/automatic navigation
can still be absent or degraded. Treat those observations as SDK capture gaps,
not as coherent replay evidence.

Pointer work and post-interaction capture are serialized through a controller
queue. An error in one queued task is caught and logged so later taps, scrolls,
and route captures continue.

A programmatic scroll (one no pointer drives: `jumpTo`, an auto-scrolling
marquee) captures no frame, so it builds no scene inventory of its own (see
[Re-sample](#re-sample-moments-plus-novelty-and-trigger)); its scroll-start,
scroll-update and scroll-end inventories are built for the viewport semantic
map only, and only once the render tree is laid out. When a frame is under
way before its post-frame callbacks, or one is scheduled, the inventory waits for the next
post-frame callback and is dropped if the session, capture lifecycle or route
changed meanwhile; otherwise it is built at once, as before. Building it with
layout dirty hit-tested stale boxes and tripped `!debugNeedsLayout` in
`RenderFractionalTranslation`. A scroll a pointer drives keeps its inventories
at once, and a scroll inventory that fails is logged and never reaches the
host's scroll notification. A scroll notification carries no pointer, so a
programmatic scroll that starts while any finger is down counts as
pointer-driven: its inventory is still built at once, and with layout dirty
it can fail (logged, inventory lost) or read stale boxes in release. Production builds no scroll inventory and
schedules nothing.

## Fingerprint schema 8

`tugboatFingerprintSchemaVersion` is currently `8`. Schema 8 renumbered the
schema for the React Native path grammar (BLE-757); it changes no Flutter or
native hash, path or rule. Hashes are 16-character SHA-256 prefixes derived
from sorted identity parts. Schema 7 changes are in
[Schema 7: interactive coverage](#schema-7-interactive-coverage-141); the
rules below are the schema 6 rules unless a section says otherwise.

### Canonical target identity

The SDK does not hash the raw Flutter element tree. `AnchorResolver` builds a
frame-scoped token map that:

1. excludes SDK chrome, hidden/offstage/zero-opacity nodes, excluded semantics,
   and content obscured by a blocking overlay;
2. removes a versioned denylist of layout, styling, animation, navigation,
   state-management, and scroll-plumbing wrappers;
3. retains salient and actionable widgets, including actionable widgets such
   as `InkWell` even when their type is otherwise denylisted;
4. assigns same-type sibling ordinals after filtering;
5. gives repeating list and grid items structural `[item:index]` tokens from
   `IndexedSemantics.index`, with traversal order as a fallback;
6. resolves a route key from a non-anonymous route name or a structural
   fallback;
7. caches the token map only for the current Flutter frame so tap resolution,
   state identity, inventories, and screenshot masking can reuse one walk.

A target fingerprint is derived from `routeKey + canonicalPath`. The serialized
`TugboatTargetAnchor` retains the canonical path, widget type, role, normalized
position metadata, enabled/actions metadata, confidence, and compact
fingerprint parts for diagnosis.

`TugboatTag` (or the `.tugboatTag(id)` extension) and a `ValueKey<String>`
add a `tagFingerprint` alias. The nearest one at or above the control wins,
and the lookup ends at the SDK's capture root, so the SDK's own root key and
anything above it are never tags. A tag is transparent to structural identity:
adding it does not change the target fingerprint, and it does not raise
confidence. With `.tugboatTag(id, accessibility: true)` the id is also
published as a `Semantics` identifier (platform accessibility identifier). The
SDK's `Semantics` node is already excluded from structural identity, and the
identifier is not part of the fingerprint or state signature. The option is
off by default. Enable it on a single control, not on a container: on a
container the identifier sits above the whole subtree, so it does not identify
the controls inside it. On Material buttons (`ButtonStyleButton` and Material 3
`IconButton`) the identifier sits on a label-less parent node with the button's
bounds rather than on the labelled button. Screen-reader focus is unchanged,
id-based lookups work, and role-based button queries do not match.
`TugboatSubView` (or `.tugboatSubView(label)`) adds a developer-owned subview
label for route-internal state and scroll attribution. `.tugboatSensitive()` is
equivalent to `TugboatSensitive`.

**Native toolkits and schema 8.** The native SDKs (Android Views, Compose,
SwiftUI) use the same number: an anchor's `schemaVersion` and
`fingerprintParts.schemaVersion` are the session engine's
`tb_session_engine_fingerprint_schema_version()` (`8`), read from the engine and
not copied (Kotlin and Swift). There is no per-toolkit schema. The number
versions the hash (sorted parts, `routeKey` + `path`, 16-character SHA-256
prefix, which the engine owns and the conformance fixtures pin) and the Flutter
canonical-tree rules. The canonical-path rules of a native toolkit are its own
(the sections below) and none of schema 7's Flutter rules apply to them: overlay
ordinals, `ListTileTheme` and `SwitchTheme`, and low-level Flutter roles are
Flutter widgets, and a native path does not depend on `enabled`. A native
toolkit never emitted a schema 6 fingerprint, so its inventory entries carry no
schema 6 `aliases`. Native anchors and Flutter anchors share the confidence
rules in [Confidence](#confidence): a tag or resource-id alias does not raise
it.

### Android Views canonicalization

The native Android SDK (`tugboat-android`, ADR 0009, Maven Central)
builds the same parts for Android Views. The hash, `fingerprintParts`, and
confidence tiers are shared; anchors add `toolkit: "view"`, which is not a
hash input.

- **Token.** The nearest platform class (`android.*`, which R8 never renames)
  in the view's superclass chain, plus `#<resource entry name>` when the view
  has a resource id. A custom `MyButton : MaterialButton : Button` is
  `Button`; androidx classes are library code, so a `RecyclerView` is
  `ViewGroup`.
- **Segments.** `Token#<ordinal>` without an id, `Token#<entry>` with one
  (`Token#<entry>#<ordinal>` when the same id repeats). Ordinals count
  same-token siblings after filtering. In `<entry>` (a resource entry name or
  a host-provided name such as a React Native `testID`), `%`, `#` and `/` are
  percent-escaped (`%25`, `%23`, `%2F`) so a name cannot add or split a
  segment. Flutter paths carry no tag ids, so Flutter has no such scheme.
- **Excluded.** Views that are not `VISIBLE`, have zero alpha or zero size,
  or are SDK-owned, with their subtrees.
- **Kept.** Actionable views (clickable, long- or context-clickable,
  checkable, editable), views with a resource id, scrollables, and maskable
  leaves (text, image, web, video, surface, texture). Everything else
  collapses. Accessibility actions are not inspected.
- **Lists.** `RecyclerView` children add `[item:<adapter position>]`;
  `AbsListView` children add `[item:<first visible position + index>]`.
- **Route key.** Inside a shown fragment: the Jetpack Navigation destination
  current when it was shown, else its tag, else its class name (`low`
  confidence, because R8 may rename it); paths start below the fragment's
  view. Elsewhere: the activity's current destination, else the activity
  class name; paths start below `android.R.id.content`. A destination is
  its route pattern without arguments (`checkout/{id}?step={s}` is
  `checkout`), else its id's entry name; Compose anchors and navigation
  facts use the same key.
- **Alias.** The `tugboatTag` view tag, else the resource entry name when no
  other view under the route root has the same id. It gives `tagFingerprint`
  and does not change the structural fingerprint. UI test tools read the
  same `android:id` as the resource-id, so `View.tugboatTag` has no
  accessibility option and the SDK installs no `AccessibilityDelegate`.
- **Confidence.** The floor of the route's and the path's. The path is
  `medium` when the target has its own id or sits in a list item, and `low`
  otherwise. An alias (the `tugboatTag` or the id's entry name) does not
  raise it, as in Flutter. The `medium` for an own id is a Views rule with no
  Flutter counterpart (Flutter gives `medium` only to an inherited list
  position): the id is part of the path itself, a structural signal that
  Flutter's widget tree has no equivalent of.
- **Obfuscated resource names.** When the SDK's own probe id does not resolve
  to its own entry name, resource ids are dropped from tokens.
- **Coordinates.** Pointer positions and scroll offsets are logical pixels
  (dp): physical pixels divided by display density.

### Compose canonicalization

The Compose adapter (`tugboat-compose`, ADR 0009, not yet published) reads
Compose content for the Views adapter, which hashes it. Anchors add
`toolkit: "compose"`, which is not a hash input.

- **Source.** The merged semantics tree of each `AndroidComposeView`,
  through `ViewRootForTest.semanticsOwner` reached with `runCatching`.
- **Token.** The `Role` (`Button`, `Checkbox`, `Switch`, `RadioButton`,
  `Tab`, `Image`, `DropdownList`), then `TextField` for editable nodes,
  `Scrollable` for nodes with a scroll range, and `Node` otherwise.
- **Segments.** `Token#<ordinal>`; ordinals count same-token siblings after
  filtering, in paint order.
- **Excluded.** Unplaced or zero-size nodes, with their subtrees.
- **Kept.** Actionable (click, long click, toggle, progress), editable,
  scrollable, maskable (text, editable text, `Role.Image`, content
  description), or tagged nodes. Everything else collapses.
- **Host path.** The `AndroidComposeView` is a kept view with the token
  `Compose`; the full path is the host's Views path followed by the node
  path (`Compose#0/Button#1`), so it is unique with several hosts.
- **Lists.** A child of a node with `CollectionInfo` adds
  `[item:<CollectionItemInfo index>]`. Without it (lazy layouts set none)
  it adds `[item]`: the order on screen changes as the list scrolls, so it
  is not identity, and such rows share one fingerprint at `low` confidence.
- **Route key.** The host view's Views route (above): the same
  `trackNavigation` route pattern without arguments, else the hosting
  activity (or the fragment around a `ComposeView`).
- **Alias.** `Modifier.tugboatTag`, then `testTag`. Neither raises confidence
  or changes the structural fingerprint.
  `tugboatTag(tag, accessibility = true)` also sets `testTag(tag)` for UI
  tests; the anchor and the structure signature are the same as without it.
  A node keeps one `testTag` (the first in the modifier chain), so the
  option is off by default; the alias is the `tugboatTag` either way.
- **Confidence.** As for Views: `medium` in an indexed list item (or for a
  host with an id), `low` otherwise, whatever the alias; floored by the
  route.
- **Semantics unavailable.** The anchor is the host view's identity
  (`Compose#0`, `toolkit` still `compose`) and the whole frame is masked.

### SwiftUI canonicalization

The native Apple SDK (module `Tugboat`, ADR 0009, CocoaPods trunk) builds
the same parts for SwiftUI. The hash, `fingerprintParts`, and confidence tiers
are shared; anchors add `toolkit: "swiftui"`, which is not a hash input.
Without VoiceOver the in-process accessibility tree of a SwiftUI hosting view
is empty, and SwiftUI text, images and buttons are not UIKit views, so
identity comes from developer tags and from the UIKit views SwiftUI does use,
plus, only when the app opts in, the accessibility tree (ADR 0010).

- **Tags first.** `.tugboatTag("checkout")` places an invisible,
  non-interactive marker view behind its content. A tap inside the smallest
  tagged frame at the point, in the same window and hosting root as the hit
  view, resolves to that tag: `tagFingerprint` (`routeKey` + `tag`),
  `widgetType: SwiftUIView`, and no `role`, `actions` or `enabled`. Its
  confidence follows the path rules below (a tag does not raise it). A screen under a sheet never wins. The tag is transparent to
  structural identity. `.tugboatTag("checkout", accessibility: true)` (off by
  default) also sets the tag as the tagged content's
  `accessibilityIdentifier`, never the marker's. A tagged tap never reads
  accessibility identifiers, so the target fingerprint, canonical path, tag
  alias and structure signature are the same with or without it. On a
  container SwiftUI gives every element inside the identifier. With two
  identifiers on one view the outermost wins, so an app identifier applied
  before `.tugboatTag` is replaced by the tag and one applied after it wins.
- **UIKit roles.** Otherwise the target is the nearest view, from UIKit
  hit-testing at the point, with a role: `TextField` (`UITextField`,
  `UITextView`), a list cell, `Scrollable` (`UIScrollView`), or
  `Representable` (a `UIViewRepresentable` host, or an app-defined view inside
  a hosting view). A tap on bare SwiftUI drawing without a tag has no target
  (`no_actionable_candidate`).
- **Accessibility tree (opt-in, ADR 0010).**
  `TugboatConfig.swiftUIAccessibilityIdentity` is `.off` by default, and
  then the tree is never built or read, even with VoiceOver running. With
  `.on`, or `.sampled(rate:)` drawn in once per process launch, and only on
  a verified iOS major (iOS 18; elsewhere as `.off`), a tap that has no
  target or resolves to a list cell or scroll view asks the tree for the
  smallest element whose frame contains the point. The descent enters only
  containers whose frame contains the point and reads at most 256
  elements. Only `accessibilityIdentifier` (tested for being set),
  `accessibilityTraits` and frames are read; labels and values never are.
  The path gets `AXIdentified#<k>` for an element with an identifier, else
  `AX<Role>#<k>` with `role` from the traits (`switch`, `button`, `link`,
  `textField`, `adjustable`, `image`, `header`; `AXElement` and no `role`
  otherwise). `widgetType` is `SwiftUIView`, with no `actions` or
  `enabled`; confidence follows the path rules (`low`, `medium` in a list
  cell). The identifier's value is never sent and is not an alias. The
  first qualifying tap of a process resolves as with the option off and
  schedules `accessibilityActivate()` on its hosting view for the main
  queue's next turn (skipped when VoiceOver or Switch Control runs); the
  tree's cost then lasts for the process. Tagged, text-input, UIKit-control
  and representable taps never ask. Sampled-in processes give some taps a
  deeper path, so a different fingerprint: an identity-source change.
- **Segments.** `Token#<ordinal>` for each role view between the route root
  and the target, plus `Host#<ordinal>` for nested hosting views. Ordinals
  count same-token siblings after filtering. Hidden, transparent and
  zero-size views are excluded with their subtrees. Visible text, images and
  layer classes never enter identity.
- **Lists.** A `List` cell (`UICollectionView` on iOS 16+, `UITableView` on
  iOS 15) adds `[item:<section>.<row>]` from its index path; a tapped cell
  ends with `Cell#0`.
- **Route key.** The name of the `.tugboatScreen` on top of the visible
  chain of navigators, else `host:<16 hex>`, the identity hash of the
  nearest hosting controller's Swift type name (`medium`; `low` when the
  type contains `AnyView`, since type-erased roots share one key), else
  `swiftui:window` (`low`).
  Paths start below that hosting controller's view. Screens belong to the
  root navigator `swiftui-screens` unless a `.tugboatNavigator(name)`
  encloses them (`swiftui-screens/<name>`, nested in the enclosing
  navigator and hosted by the `.tugboatScreen` around it). The visible
  chain runs from the root through the child navigator, hosted by the top
  screen or by no screen, whose top screen is on screen (between
  `onAppear` and `onDisappear`), the most recently appeared where several
  are (a child with no host only when its appearance is newer than its
  parent's own); its deepest top screen is the key, the route the last
  `session_start` seed ends on. A tab switch changes the key to the shown
  tab's top without a navigation fact. A sheet's screen keys the targets
  inside the sheet, whether it is a route on the presenting navigator or
  the root of the sheet's own navigator. `presentation:` sets the route's
  `overlayKind`, never the route key.
- **Confidence.** The floor of the route's and the path's. The path is
  `medium` inside a list cell and `low` otherwise (and `low` through a
  fail-closed box). A tag does not raise it. Accessibility-tree segments
  never raise it.
- **Coordinates.** Pointer positions and scroll offsets are points in window
  coordinates; scroll offsets are relative to the resting start of the
  content (the adjusted inset included).

### React Native canonicalization

Contract change, awaiting user sign-off (BLE-731); decided in BLE-726 and
recorded in [ADR 0009](../decisions/0009-shared-session-engine.md#amendment-react-native-identity-2026-11-29).
Status: **specification for the 0.1.0 hosts.** The Android and Swift hosts
implement exactly this and the conformance fixtures pin it.

React Native identity is resolved by **native hit-testing**, not in
JavaScript. The Android host (`tugboat-android`) and the Swift host
(`Tugboat`) walk the native view tree under the React Native root and emit
one **shared path grammar**. The hash, `fingerprintParts` and confidence
tiers are shared. Anchors carry `toolkit: "react-native"`, which is not a hash
input. JavaScript supplies the route key and, for list rows, an index hint;
it never builds or hashes a path.

**Grammar.**

```
canonicalPath = [ window "/" ] segment { "/" segment }
window        = "Window#modal"
segment       = token "#" name                   ; own usable testID, first view with that name in its scope
              | token "#" name "#" ordinal       ; second and later repeats of one name in one scope (ordinal from 1)
              | token "#" ordinal                ; no usable testID (ordinal from 0)
              | "[item:" index "]"               ; list row with the hint; index is decimal, no padding
token         = role-token | host-token
role-token    = "View" | "Text" | "Image" | "Scrollable" | "TextInput"
              | "Switch" | "Pressable" | "Node"
host-token    = ALPHA { ALPHA | DIGIT }          ; only for a view that is not a React Native view; per OS
```

Consumers compare segments after lower-casing, so `Pressable#Save` and
`Pressable#save` are one normalized path; do not rely on case to tell two
controls apart.

**What is a React Native view.** A view is a React Native view when React
Native manages it, that is, it has a React tag. Every other view is **not** a
React Native view: the toolbar inside a `react-native-screens` header, a native
alert, a view added by native code. A React Native view never takes a native
class name. A view that is not a React Native view takes the **host token** its
host already uses for native views (`Button`, `ViewGroup`, and so on on
Android; the UIKit tokens on iOS) and follows that host's existing kept rules.
Host tokens are per OS and are not part of the cross-OS comparison. No `RCT`,
`React*`, `Android*` or `android.*` name ever enters a segment for a React
Native view.

- **Role tokens (portable, versioned).** First proposed in the
  [React Native design note](../../internal/docs/plans/2026-11-27-react-native-adapter-design-note.md#10-identity-canonicalization-for-toolkit-react-native);
  the table in this section is the contract.

  | Token | A React Native view that is |
  | --- | --- |
  | `TextInput` | the native text input of `TextInput` |
  | `Switch` | the native switch of `Switch` |
  | `Scrollable` | any scroll host, vertical or horizontal (a carousel is the same token on both OSes) |
  | `Image` | an image view |
  | `Text` | a text view (`Text` leaves are kept, see Kept) |
  | `Pressable` | a tap target that no earlier row matches: Android `clickable` or long-clickable; iOS an accessibility element (`isAccessibilityElement`). React Native has no separate button host, so its `Button` is a `Pressable` |
  | `View` | the plain container view (`View`), when no earlier row matches |
  | `Node` | any other React Native view whose class is in no row above, such as a `react-native-svg` or map view |

  **Precedence.** A view takes the **first** token that applies, in this
  order: `TextInput`, `Switch`, `Scrollable`, `Image`, `Text`, `Pressable`,
  `View`, `Node`. So an Android `TextInput` or `Switch`, which is also
  `clickable`, is `TextInput` or `Switch`, never `Pressable`, and the same
  React Native component gets the same token on both OSes. Each host owns a
  versioned table from its native classes to these tokens and checks it against
  the React Native versions it supports. The tokens are the contract; the class
  names are not. A third-party React Native component gets a role token, or
  `Node`, never its JavaScript name (Hermes release builds minify those).
- **`testID` usable or not.** A `testID` is **not usable** when any of these
  holds, tested on the raw value before escaping:
  (a) it is empty;
  (b) it matches `^[0-9]+$`;
  (c) it contains `[0-9]{4,}`;
  (d) it contains `[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}`;
  (e) it contains `[0-9a-fA-F]{16,}`;
  (f) it contains `@`;
  (g) it is longer than 64 UTF-8 bytes.
  Both hosts take these rules from **one fixture file** of accepted and
  rejected values, and a host passes it before it ships. Rule (b) is what keeps
  `testID="7"` from looking like an ordinal, since consumers strip a trailing
  `#<digits>` as an ordinal. **This floor is frozen for schema 8.** BLE-631
  (the data-derived filter shared by every toolkit) may add rules only behind a
  fingerprint schema bump, because a new rule changes the paths of the
  `testID`s it rejects.
- **Not usable, or switched off, means absent.** A view whose `testID` is not
  usable, or any view while `identity.testIdInPath` is off, is treated as if it
  had **no `testID`** for every rule here: its segment name, the alias, and
  whether a plain view is kept. A plain `View` is kept only with a usable
  `testID`, so turning the switch off removes the `View` segments; it does not
  turn them into `View#<ordinal>`.
- **Segments.** `token#<testID>` for a view with a usable `testID`, else
  `token#<ordinal>`. In `<testID>`, `%`, `#` and `/` are percent-escaped
  (`%25`, `%23`, `%2F`), as for the other native toolkits; the usable rules run
  on the raw value first.
- **Ordinals.** Ordinals are **0-based** and count, in native child order (not
  drawing order or `zIndex`), the kept views with the **same full token** (role
  or host token, and name) whose nearest kept ancestor, list item, **screen
  marker** (BLE-738, see Route key) or window root is the same. A named view therefore does not shift the ordinals of
  unnamed siblings. The first view with a given name is `token#<name>`, the
  second `token#<name>#1`, the third `token#<name>#2`; unnamed views are
  `token#0`, `token#1`, and so on. `[item:N]` scopes the ordinals of everything
  inside it; so does a screen marker, with no segment. This is what the Android host's `CanonicalPath.kt` does today; the
  Swift host matches it.
- **Excluded.** Views that are not visible, have zero alpha or zero size, or
  are SDK-owned, with their subtrees. React Native's own view flattening
  applies before this walk (layout-only views have no native view), on both
  OSes.
- **Kept.** `Pressable`, `TextInput`, `Switch` and `Scrollable` views, `Text`
  and `Image` leaves (maskable), and any other React Native view (`View` or
  `Node`) with a usable `testID`. Everything else collapses and adds no
  segment. Both hosts must keep the same set; otherwise ordinals drift between
  OSes (see the guarantee below).
- **Target.** From the view the OS hit-test returns, the target is the nearest
  view at or above it whose token is `Pressable`, `TextInput` or `Switch`. If
  there is none, it is the nearest kept view at or above it. If there is none,
  the tap has no target (`no_actionable_candidate`). The path ends at the
  target, on both OSes. Accessibility-element status is not the test: React
  Native `Text` is accessible on iOS by default and would otherwise win over
  the `Pressable` around it.
- **Transparent views.** A view with **no React tag** whose nearest tagged
  ancestor has the token `TextInput`, `Switch`, `Image`, `Text` or `Scrollable`
  is part of that component. It adds no segment, is not counted for ordinals,
  and a hit on it is a hit on that ancestor; tagged views below it attach to
  that ancestor. Checked against React Native 0.88.1 sources (the Swift
  implementer re-checks 0.87 and the Android implementer both versions):
  on iOS `RCTTextInputComponentView` adds an untagged `RCTUITextField` or
  `RCTUITextView`, `RCTSwitchComponentView` and `RCTImageComponentView` set an
  untagged `UISwitch` or image view as `contentView`, and
  `RCTScrollViewComponentView` adds an untagged `RCTEnhancedScrollView` and a
  `_containerView` between the component view and its tagged children; on
  Android `ReactEditText` and `ReactScrollView` are themselves the tagged
  views, and any internal child of those classes is covered by the same rule.
  A view under a `Pressable`, `View` or `Node` is not covered (the header
  toolbar of `react-native-screens` keeps its host tokens). A UIKit scroll
  view's host token spelling is `Scrollable`, but it is never a role token and
  never appears in a React Native path under this rule.
- **Native chrome (iOS hosting views).** Inside a hosting view under the React
  Native tree (the container of the iOS navigation bar and similar chrome), the
  target is the `UIControl` under the finger, and the path ends
  `Host#<k>/Control#<n>`, where `n` is the ordinal of that control among all
  controls of the host in subview order (the bar title is not counted). The
  walk to the control passes through the host's zero-size container views.
  This is an exception to the Target rule (the kept host is never the target)
  and to Excluded (zero-size containers are walked, not dropped, for this
  case). A tap on a non-control area of the host (title, empty space,
  SwiftUI text) has no target. A React Native view inside a hosting view
  (a custom `headerLeft` or `headerRight`) follows the React Native rules
  above, so a `Pressable` there is a target by the normal rule and takes
  priority over the `UIControl` rule. On Android the equivalent is the
  `react-native-screens` header back button, `ImageButton#0`, reached through
  the host tokens.
- **Lists.** A list row adds `[item:<index>]`, where `<index>` is the **data
  index** of the row in decimal with no padding, not its position among
  attached views. A nested list gives one `[item:N]` per level. The segment
  replaces the row view's own segment (unlike Android Views, where
  `CanonicalPath.kt` appends the kept row's own segment after `[item:N]`; do
  not reuse that line). A hinted row is not counted in its siblings' ordinals.
  It is the form every consumer already parses (`[item:N]`; BLE-729).
  **Carrier of the hint (pinned by BLE-729):** an `index` prop on a native
  wrapper component around the cell, which each host reads from its native
  view. JavaScript sets props only; the wrapper's native side stores the index
  where the host reads it.
  - JavaScript wrapper: `Tugboat.ListItem` (`index` plus the props of `View`).
    `Tugboat.CellRenderer` is a `CellRendererComponent` that renders one per
    cell with the cell's `index` (for a `SectionList`, the flat index that
    counts headers and footers). An app opts in per list; there is no automatic
    wrapping, because React Native has no hook for all lists. The wrapper sends
    only a whole number from 0 up; anything else is no hint.
  - Native component: `TugboatListItemView`, one prop `index` (Int32; below 0,
    the default, is no hint).
  - Storage the host reads: Android the view tag `R.id.tugboat_list_item_index`
    (an `Int`), set with `TugboatAdapters.setListItemIndex(view, index)`; iOS an
    associated object set with `TugboatAdapters.setListItemIndex(_:on:)`. A
    row wrapper (the plain view `Tugboat.ListItem` renders) is a path segment,
    never a tap target and never the fallback target, with or without a
    `testID`: a tap on a row's empty area resolves to the nearest kept ancestor
    (or no target), the same on both hosts. A view that is itself a `Pressable`,
    `TextInput` or `Switch` and carries the hint is still the target, with the
    `[item:N]` segment in place of its own.
  - Fixture: `conformance/fingerprint/react_native_list_item/rows.json`, run by
    both hosts' tests.

  **The marked
  cell must set `collapsable={false}`** (the wrapper does), or view flattening
  removes the native view that carries the hint. A row without the hint gets no list segment: its
  descendants carry ordinals among the **currently attached** children, which
  shift when the list scrolls, so two rows can share a fingerprint and the
  path is `low`. FlashList and other list components need their own hint and
  are later.
- **Window segment.** A target is in the **main surface** when it is under the
  React Native root view the SDK started on and, on iOS, not inside a presented
  view controller. Every other target starts with the single segment
  **`Window#modal`**. The test per OS:
  - **Android:** the target's window decor view is not the main activity's (a
    `Modal` is a `Dialog` window, as are app dialog and popup windows). The
    rest of the path is relative to that window's `android.R.id.content`; the
    untagged `DialogRootViewGroup` that React Native puts there is a host view
    that collapses.
  - **iOS:** the target is in another `UIWindow`, or inside the view of a
    presented view controller. React Native presents `Modal` with
    `presentViewController` from `RCTModalHostViewComponentView`, so a `Modal`
    stays in the **same** `UIWindow` and the window test alone never fires; the
    controller test does. The rest of the path is relative to the view of the
    topmost presented controller that holds the target
    (`RCTFabricModalHostViewController.view` for a `Modal`, whose untagged
    root view collapses), else to that window's root view controller's view.

  The segment starts the path of a target that has at least one kept view
  below it; it is never a path of its own (the grammar needs a segment after
  the window). A tap on the modal's own root, with no kept view at or above
  the hit, has no target and is `no_actionable_candidate`, as the same tap on
  the main surface is, and as Android's resolver ends it. Chosen because: it
  reuses the `Token#<name>` form, so no consumer parser changes (a trailing
  `#<digits>` strip leaves `Window#modal` alone, because `modal` is not
  digits); it cannot collide with a role token or a `testID` segment, since
  `Window` is not a role token; `[...]` stays reserved for list hints; and one
  literal covers `Modal` on Android (a dialog window) and iOS (a presented
  modal), where the two OSes use different native window types. The literal
  carries no name, so it holds no user data. Without it the first kept view of
  a `Modal` collides with the first kept view of the screen below, which
  BLE-726 measured. Modals stacked on a modal share `Window#modal` (see the
  known limits).
- **Route key.** The name path of the nearest enclosing React Navigation
  route, without params (`Tabs/Home`), supplied by JavaScript, else `rn:root`
  (`low`). **The same string on Android and iOS** (BLE-687): neither host
  derives a React Native route key from a fragment, activity, view controller
  or window, and a native anchor and a navigation fact name the same route. A
  modal does not change the route key; the window segment separates it.
  - **Screen markers (BLE-738).** A control outside the focused leaf screen (a
    tab bar, a JavaScript header) is enclosed by the route that hosts it, not by
    the focused leaf, so it keeps one fingerprint on every tab. JavaScript marks
    each screen container with a plain `View` whose `nativeID` is
    `tugboat-route:<route key>` (`Tugboat.screenLayout`, for React Navigation's
    `screenLayout` option; Expo Router takes the same option), and reports a map
    from route key to the route's own path (`Tabs`, not its focused leaf
    `Tabs/Home`; Expo Router's `__root` prefix dropped as for navigation facts).
    Both hosts walk up from the target (the view the path ends at) through its
    ancestors and use the path of the first marker whose key is in the map; with
    no marker, or only unknown keys (a screen that is leaving), the route key is
    the focused route path. The nearest marker wins, so a control inside a
    screen is rooted at that screen. The walk reads the marker and nothing else
    from it; the route key's confidence is unchanged (`high` once a route is
    named).
  - **The marker is an ordinal scope, not a segment.** It is neither a segment
    nor a kept view and never an alias or a target: it has no `testID`, so it
    is an unnamed `View`. But it scopes ordinals like a list item without the
    segment: ordinals (unnamed `token#n` and named repeats `token#name#n`)
    count the kept views with the same full token whose nearest kept ancestor,
    list item, screen marker or window root is the same. Counting from outside
    a marker does not descend into it, and a view inside a marker counts only
    among the views of that marker's own scope. A tab bar button therefore has
    the same ordinal, path and fingerprint on every tab (`Pressable#0`,
    `Pressable#1`), whatever the focused screen holds; without the rule, an
    unnamed button is `Pressable#(k + i)` for `k` unnamed controls in the
    focused screen, and two buttons collide across tabs. Every marker view
    scopes, whether or not its key is in the reported map, so a path does not
    depend on report timing. The rule is a no-op for a host with no marker
    provider (native views are untouched). This is the only `nativeID` any
    host reads, and only for the route key and this scope. Set `screenLayout`
    on every navigator down to the innermost: a marker on an outer navigator
    only roots every control in every tab at the outer route. Fixture:
    `conformance/fingerprint/react_native_route_marker/scope.json`, run by both
    hosts' tests (added with the BLE-738 change).
- **Alias.** The nearest usable `testID` at or above the target gives
  `tagFingerprint` and does not change the structural fingerprint beyond the
  segment rule above. `<Tugboat.Tag id>` gives the same alias without a path
  segment. `accessibilityLabel`, placeholder, visible text and `nativeID` never
  enter the path or the alias (the one exception is the `tugboat-route:` screen
  marker, read only for the route key).
- **`identity.testIdInPath` (default on).** On, a usable `testID` is the
  segment name. Off, every `testID` is treated as absent (see above): every
  segment is `token#<ordinal>` and a `testID` gives no alias either;
  `<Tugboat.Tag id>` is the stable alternative. The switch is read at start and
  is the same on both hosts.
- **Privacy: `testID` must carry no user data.** `canonicalPath` and
  `fingerprintParts` leave the device in clear, and the usable rules above
  cannot recognize every pattern (`checkout-jane-doe`). An app that builds
  `testID`s from user data sets `identity.testIdInPath` to `false` or fixes its
  `testID`s. The integration docs say so.
- **Confidence.** As Views: the floor of the route's and the path's. The path
  is `medium` for a usable own `testID` or a hinted list row, `low`
  otherwise. An alias does not raise it, and `high` is reserved.
- **Coordinates.** dp on Android, points on iOS, origin at the target's own
  window (a `Window#modal` target uses the modal's window origin, not the main
  window's).

**Worked examples.** Paths are below the route root and are the same on
Android and iOS (after the transparent-views and target rules).

| Screen, tap | Path | Confidence |
| --- | --- | --- |
| `Pressable testID="save"` holding a `Text`; tap the label | `Pressable#save` | `medium` |
| A `Pressable` with no `testID`, beside the one above | `Pressable#0` (the named sibling does not shift it) | `low` |
| `FlatList`, hinted row 12 (cell wrapper, `collapsable={false}`) holding a `Pressable` with no `testID` | `Scrollable#0/[item:12]/Pressable#0` | `medium` |
| Same row, no hint | `Scrollable#0/Pressable#<k>`, `k` among attached rows | `low` |
| `Modal` holding `Pressable testID="close"` | `Window#modal/Pressable#close` | `medium` |
| `Pressable` (no `testID`) holding `TextInput testID="email"`; tap the input | `Pressable#0/TextInput#email` | `medium` |
| `Pressable testID="7"` (rule b) | `Pressable#<k>`, no alias | `low` |
| `Pressable testID="550e8400-e29b-41d4-a716-446655440000"` (rule d) | `Pressable#<k>`, no alias | `low` |

On iOS the `TextInput` row's hit view is the untagged `RCTUITextField`, and the
`FlatList` row sits under an untagged `RCTEnhancedScrollView` and container
view; the transparent-views rule removes both, which is why the paths match.
In the last two rows `k` counts unnamed `Pressable` siblings from 0 in child
order.

**Guarantee, narrowly stated.** Inside one build and one fingerprint schema
version, the same source and the same React Native version give the same
fingerprints across launches, as for every toolkit. **Cross-OS equality is
best effort and not a release gate.** An app's Android and iOS builds produce
the same `fingerprint` for a control only where both OSes keep the same set of
views and give the control the same role token, which holds for controls with
a usable `testID` and the same role token on both OSes, and for simple
screens; it is not promised for unnamed controls. Android keeps text and
image leaves, so iOS keeps them too, or ordinals drift. `tagFingerprint` is
not the cross-OS claim: no consumer reads it today. The route key does match
across OSes, which is what the Atlas cross-platform fallback joins on first.
The release gate is per OS: a fixed interaction script, 3 launches, zero
fingerprints shared by two distinct controls, and an iOS measurement that
control taps without `testID` resolve to a control (reopen JavaScript
identity under about 90%).

**Schema rule for React Native grammar changes.** The fingerprint schema
number is global (`tb_session_engine_fingerprint_schema_version()`; there is no
per-toolkit schema), and Atlas corpora are keyed by it, so this grammar ships
**with a bump to schema 8** (approved by the user on 2026-11-29, BLE-757; no
consumers of the old numbering exist yet). From schema 8 on, a change to the
role tokens, a host's role table, the kept set, the ordinal rule, the usable
`testID` rules or the window segment changes fingerprints and needs another
fingerprint schema bump. Paths from 0.0.x (platform tokens such as
`ViewGroup`) were produced under schema 7 and differ from this grammar, so the
two never share a schema number. An app picks up the new grammar only by
shipping a new build, and corpora are keyed by build and schema, so old and new
paths do not mix. The one-off cost: **fingerprint aliases and findings
from 0.0.x builds do not carry over**, and dashboard dedupe
(`digest([route, fingerprint])`) restarts for those controls. The 0.1.0
changelog says so.

**Known limits.** Stacked modals share `Window#modal`. A `react-native-screens`
modal screen is a presented view controller on iOS (`Window#modal`) but a
fragment in the main window on Android (no window segment), so the same screen
differs across OSes. Un-hinted list rows
(FlashList, custom lists) have window-relative ordinals. `Text onPress` is
handled in JavaScript, so it resolves to the `Text` leaf and not a
`Pressable` until a later release. A `View accessible` with no press handler
is `Pressable` on iOS but `View` (or collapsed) on Android, so a named one
differs across OSes (`Pressable#card` against `View#card`). `Control#<n>`
ordinals in native chrome shift when bar items are added, removed or hidden
(removing "Edit" gives "Share" the fingerprint Edit had), the same limit as
unnamed React Native siblings; and they depend on the iOS version, because the
hosting view and its subview order are private UIKit structure (stability
across iOS versions is unverified, so one build can give different
fingerprints for native chrome on different iOS versions). Role-table entries
depend on the React Native version, so a table change follows the schema rule
above. Path matching by screen class (`screenClassKey` in Context Graph) has
nothing to match in a React Native path, which has only role tokens; that
already holds for Android Views.

### Locale evidence

The capture root observes the active Flutter `Localizations` locale when the
SDK is installed in the app builder. Sessions and events carry a normalized
locale object with `language`, optional `country` and `script`, and a BCP 47
`tag`. A runtime transition emits `locale_changed` on the evidence stream.

The HTTP collector `session_start` carries the initial active app locale. Later events carry the
current locale directly. `TugboatReplay.setLocale(...)` supports hosts where
the capture root cannot observe `Localizations`.

Atlas may use locale to select labels or group observations. Locale must not
namespace or alter the structural fingerprint.

### State identity

Version 0.8.0 and later do not write state identity. State anchors and
signatures remain internal legacy model data only. New event, inventory,
semantic-map, diagnostic, debug, and provenance JSON omit them. Use route
evidence, target anchors, and frame hashes for raw replay facts.

### Confidence

Confidence is the floor of route and structural evidence:

- `high`: reserved. No target anchor is `high` today, in Flutter or in the
  native SDKs: an alias does not raise confidence. In Flutter a
  `ValueKey<String>` on any ancestor also counts as a tag; native aliases
  (`tugboatTag`, `testTag`, a resource entry name) are treated the same so
  that one rule covers every toolkit. A route key can still be `high`, but a
  target anchor is the floor of route and path, and a path is at most
  `medium`.
- `medium`: usable structural path and/or structural route fallback;
- `low`: ambiguous structure, bare collapsed item, or insufficient actionable
  evidence.

Confidence is evidence quality, not a uniqueness guarantee. Consumers should
corroborate low-confidence matches rather than treating them as ground truth.

In exploration mode (scene inventory emission on), a `tap` interaction that
carries a `targetFingerprint` also carries the fields below. Production taps
(since 0.12.4) carry `routeKey` only and keep the rest of the lean envelope
(`route` and `targetFingerprint`):

- `fingerprintConfidence`, as above. An inventory snap and the semantic
  inventory fallback are `low`.
- `fingerprintSource`: how the fingerprint was resolved. `pointerDown` (the
  pointer-down hit test), `snap` (a pathless hit re-anchored to the smallest
  interactive inventory element under the tap) or `inventory` (taken from an
  inventory entry).
- `routeKey`: the resolved route key the fingerprint was hashed under, the same
  value an inventory carries as its `routeKey`. `route` stays the raw origin
  route captured at pointer-down. A consumer joins a tap to an inventory on
  `(routeKey, targetFingerprint)`; `route` alone does not join for dialogs,
  unnamed pages and anonymous sheets, whose route keys are not the raw route.
  Production taps carry it too: it is the key already computed for their
  fingerprint, so it changes no fingerprint, route key or inventory hash.
  Taps from SDKs before 0.12.4 do not carry it in production.
- `surface`: `{ "kind": ..., "widgetClass": ... }`, the same object the tap's
  inventory carries (see below).

### Surface

Every scene inventory carries `surface`, and exploration `tap` interactions
carry the surface of the inventory they resolved against. Production taps do
not. It is text-free evidence and not part of identity: it is not an input to
any fingerprint, `canonicalPath`, `routeKey`, `inventoryHash` or the inventory
de-duplication key, and it does not change `route`.

- `kind`: `page`, `sheet`, `dialog`, `popup` or `menu`, from the runtime type of
  the route that is current when the inventory is built. `ModalBottomSheetRoute`,
  `CupertinoModalPopupRoute` and `CupertinoSheetRoute` are `sheet`;
  `DialogRoute`, `RawDialogRoute` and `CupertinoDialogRoute` are `dialog`; the
  framework's private popup-menu and dropdown routes are `menu` (matched on the
  type name); any other `PopupRoute` is `popup`; everything else is `page`.
  A `RouteSettings.name` does not change the kind. It is separate from
  `route_change.overlayKind`, which keeps its own closed set and matches type
  names more loosely: a custom `PopupRoute` whose type name contains
  `BottomSheet` or `Dialog` (`_PaywallBottomSheetRoute`) is `overlayKind:
  sheet` or `dialog` but `surface.kind: popup`. A build that obfuscates type
  names loses the sheet, dialog and menu matches.
- `widgetClass`: for sheets, dialogs and popups, the first app-level widget
  class below the route's overlay host, named as in the elements' canonical
  paths (`DisplayFeatureSubScreen#0/BottomSheet#0/RawGestureDetector#0/MySheet#0/...`
  gives `MySheet`, and honors `widgetNames`). It is read from the retained
  token tree and omitted rather than guessed: when the retained tree has more
  than one root besides the modal barrier or forks above the candidate, when
  the first widget after the host plumbing is a control, a list item, a
  non-composite widget or a known framework content widget (`AlertDialog`,
  `ListTile`, `DraggableScrollableSheet`, ...), and always for `page` and
  `menu`. A private widget class never reaches the canonical path, so a sheet
  built by `_MySheet` has no `widgetClass`; so does an inline builder that
  returns framework widgets, and a sheet over a shell (for example a bottom bar
  outside a nested navigator), where the shell is a second retained root in
  the same overlay entry as the sheet's host. A root in an overlay entry of
  its own (a text selection toolbar, a toast in an app overlay above the
  `Navigator`) is transient and does not hide the class.
  - A root is a retained widget with no retained parent left once the modal
    barrier has hidden what is under it. An app widget between the SDK's root
    and the `Navigator` (a provider or overlay host in the `MaterialApp`
    builder) is such a hidden parent and does not stop the surface from being
    named.
  - Two framework containers are looked through when their one retained child
    is the next link: for a `dialog` only, a `Dialog`
    (`Dialog.fullscreen(child: CouponDialog())` gives `CouponDialog`), and,
    for a `popup` only, the `Scaffold` a custom popup route builds around its
    builder when that child is the body (`Scaffold(body: builder(context))`).
    A sheet whose builder returns a `Dialog` or a `Scaffold`, and a dialog
    whose builder returns a `Scaffold`, are not looked through, and a
    `Dialog` with more than one retained child names nothing.
  - A host-named route keeps its name as `routeKey` and still reports
    `widgetClass`, so one named popup route reused for two paywall classes has
    one route key and two `widgetClass` values.

Two anonymous sheets with the same type argument share a `routeKey` such as
`ModalBottomSheetRoute<bool>`, so `surface.widgetClass` is what tells them
apart. A host can also give the route a stable, readable key today by naming it:

```dart
showModalBottomSheet<bool>(
  context: context,
  routeSettings: const RouteSettings(name: '/checkout/payment-method'),
  builder: (_) => const PaymentMethodSheet(),
);

showDialog<void>(
  context: context,
  routeSettings: const RouteSettings(name: '/checkout/confirm'),
  builder: (_) => const ConfirmDialog(),
);
```

The name becomes `route` and `routeKey`, unless it starts with `_` or contains
`PageRoute`, `ModalRoute`, `CupertinoPageRoute`, `MaterialPageRoute`,
`DialogRoute` or `PopupRoute` (those still fall back to a structural key). Names
are developer-authored identity strings and must not carry user or tenant data.

### Bounds, viewport and scroll

Every scene inventory element carries `boundsNorm`, and every inventory built in
exploration mode carries `viewport` and, when it has one, `scroll`. All three
are text-free geometry evidence and not part of identity: none is an input to
any fingerprint, `canonicalPath`, `routeKey`, `inventoryHash` or the inventory
de-duplication key. Production taps never compute them.

**`boundsNorm`** is `{ left, top, width, height }` as fractions of the capture
boundary's render box (`TugboatCaptureBoundary`, the SDK's root). It is the
element's **paint bounds** (`RenderBox.paintBounds`, transformed into the
boundary) and not its hit-test box: a control that pads its tap target beyond
its paint box, or hit-tests outside it, is not described by it. It is **not
clipped**: a row half scrolled out of its list, or an element sticking out of
the boundary, keeps coordinates below 0 or above 1. Elements that do not overlap
the boundary at all are not in the inventory.

**`viewport`** says what `boundsNorm` is a fraction of, so a consumer can get
display pixels exactly:

```json
"viewport": {
  "widthPx": 390.0, "heightPx": 770.0,
  "devicePixelRatio": 2.0,
  "boundaryOffset": { "left": 10.0, "top": 30.0 },
  "insets": { "top": 48.0, "bottom": 34.0, "left": 3.0, "right": 5.0 },
  "keyboardInset": 0.0,
  "referenceFrame": "captureBoundary"
}
```

- **Units: every value is in Flutter logical pixels** of the render view
  (device-independent pixels, the coordinates `RenderBox.localToGlobal` and
  pointer events use), not device pixels, despite the `Px` in the names of
  `widthPx` and `heightPx` (and `offsetPx` and `maxExtentPx` below). Multiply
  by `devicePixelRatio` to get device pixels.
- `devicePixelRatio` is the render view's own ratio of device pixels to those
  logical pixels (its `ViewConfiguration`). It is `FlutterView.devicePixelRatio`
  unless the host scales its UI through its binding: a host that sets the
  ratio to `1.75 * 1.0549` on a 1.75 phone lays out 390 logical pixels wide,
  and the view's own 1.75 would put every box 19 to 72 px off.
- `widthPx` and `heightPx` are the size of the capture boundary's box in those
  logical pixels, after every transform between it and the view (a
  `Transform.scale`, a `FittedBox`): the box `boundsNorm` is a fraction of. With
  no transform it is the boundary's layout size. It can be smaller than the
  display (system bars, insets, host layout around the SDK's root).
- `boundaryOffset` is the top-left of that box in the view's logical
  coordinates.
- `insets` is the view padding (`FlutterView.viewPadding`: status and navigation
  bars, cutouts), top, bottom, left and right, divided by `devicePixelRatio`.
  It is not reduced by the keyboard and is read from the view, so a
  `MediaQuery` override inside the app does not change it.
- `keyboardInset` is the bottom view inset (`FlutterView.viewInsets.bottom`)
  divided by `devicePixelRatio`, 0 when no keyboard is shown.
- `referenceFrame` is always `captureBoundary`: the only frame boxes are
  normalized in.
- The object is left out when the boundary has no laid-out `FlutterView` to
  read.

To place an element on a screenshot, scale the box by the frame it is measured
in:

- Of an image of the capture boundary alone: `x = boundsNorm.left *
  imageWidth`, and likewise for `top`, `width`, `height` with the image size.
- Of a screenshot or accessibility dump of the whole Flutter view, in device
  pixels:
  `x = (boundaryOffset.left + boundsNorm.left * widthPx) * devicePixelRatio`
  and `y = (boundaryOffset.top + boundsNorm.top * heightPx) * devicePixelRatio`;
  `width = boundsNorm.width * widthPx * devicePixelRatio` and
  `height = boundsNorm.height * heightPx * devicePixelRatio`. These are pixels
  of the Flutter view. They are display pixels only when the view fills the
  display: the view's own position on the display (split screen, multi-window,
  an embedded view) is not reported. The formula is exact for any translation
  and scale between the boundary and the view, including a host binding that
  scales the whole UI; under a rotation or skew `widthPx`, `heightPx` and
  `boundaryOffset` describe the boundary's axis-aligned bounding box, so it is
  approximate.

**`visibleFraction`** (per element) is the share, from 0 to 1 rounded to three
decimals, of the element's paint box that is inside the capture boundary and
not clipped by an ancestor: the box is intersected with the boundary and with
the approximate paint clip (`describeApproximatePaintClip`) of every render
ancestor below the boundary, such as a scrollable's viewport or a `ClipRect`,
then divided by the full box area. It is **omitted when the element is fully
visible** (1.0 after rounding) and absent when it cannot be told. `0.0` is a
real value: an element a list builds in its cache extent, or one wholly
scrolled out of a list that still lies inside the boundary, is listed with
`visibleFraction: 0.0`. Elements are never dropped for being clipped, so the
inventory and its hash are the same with or without the field. Its known
limits:

- It is geometric clipping only. It does not see occlusion by other widgets
  (an app bar or bottom bar over a list, a sheet over a page), opacity, or
  `Offstage` and `Visibility`.
- A rounded or custom clip counts as its bounding rectangle, and a rotated clip
  as its axis-aligned box.
- An element that has no paint area or a clip that throws is treated as
  unclipped.
- An entry that the exploration tap path adds to an inventory only because the
  tap landed on it has no `visibleFraction`.

**`codeChain`** (per element, and on the tap `targetAnchor` and the collector's
interaction `targetAnchor`) is exploration-only evidence of where in the app's
code a control was created: up to eight strings of the form
`Type@<path under lib/>:line:column`, **nearest first**, where `Type` is the
widget's class name, for the control and its ancestors whose creation location
is under the app's own `lib/`. Framework and package widgets are left out.

It is recorded only when all three hold: the SDK is in exploration mode
(`emitSceneInventory`), Flutter tracks widget creation, and the build passed
`--dart-define=TUGBOAT_CODE_ROOT=<absolute path to the app's lib/>/` (an
absolute path, not just `/`; a missing trailing slash is added). Otherwise no
`codeChain` key appears and no creation location is read
(`isWidgetCreationTracked()` still runs in exploration mode). When exploration
mode and tracking are on but the define is missing or not an absolute path, the
SDK logs one line once per process saying so (no paths).

`flutter run` tracks widget creation by default in debug and profile, and so do
`flutter build apk` and `flutter build appbundle`; `flutter test` tracks (it has
no profile mode). On iOS, `flutter build ios` and `flutter build ipa` do not
register the tracking flag, so they write `TRACK_WIDGET_CREATION=false` and do
not track; an iOS exploration build should use `flutter run` or a direct Xcode
build (a direct `xcodebuild` tracks when the variable is unset or true).

Release safety: a release build never records `codeChain`, for two reasons. The
SDK returns before reading anything when `kReleaseMode` is true, and the Flutter
tool forces widget creation tracking off in release builds, even with the flag,
so Flutter has no locations to give. A debug or profile build can record it, but
only with exploration mode on and the define set at build time. The SDK reads
the locations from Flutter's public widget inspector and keeps those of the
control and its ancestors that are under the define's directory.

An entry holds an app source path and a position, never user data, text or
screenshots. It is never input to a fingerprint, canonical path, route key,
`inventoryHash` or de-duplication key, so the same app with and without it has
the same identities.

**`scroll`** is `{ "offsetPx": ..., "maxExtentPx": ..., "axis": "vertical" }`,
the position of the inventory's **primary vertical scrollable**: among the
vertical `Scrollable`s in the retained tree of the current surface, the one
whose viewport shows the largest area inside the capture boundary (ties go to
the first in tree order). `offsetPx` is `ScrollPosition.pixels` and
`maxExtentPx` is `ScrollPosition.maxScrollExtent`, both logical pixels and equal
to the app's `ScrollController` values; `maxExtentPx` is left out for an
unbounded list. Horizontal scrollables and scrollables inside a text field
(`EditableText`) never count, and `scroll` is omitted when none qualifies. A
nested scroll view that is not the largest is not reported, reverse lists
report the raw `pixels`, and a page with two equally large vertical lists
reports the first.

`viewport` and `scroll` are not part of the inventory de-duplication key
(`routeKey`, `inventoryHash` and the scroll context). Two inventories of the
same route and hash at different scroll offsets or insets are emitted only when
a scroll event makes the scroll context differ.

### Re-sample: moments plus novelty, and `trigger`

Every scene inventory carries `trigger`, the reason it was taken:

| `trigger` | Taken when |
| --- | --- |
| `initial` | the first capture of a session |
| `resume` | the app returns to the foreground |
| `route` | the visible route changes |
| `tap` | a tap, at pointer-up or by its after-capture; a re-sample after a tap |
| `scroll` | a frame captured during a scroll or at its end; a re-sample after a scroll end |
| `gesture` | the after-capture of a swipe, pan or zoom; a re-sample after one |
| `settled` | a re-sample with no interaction (a page that loads) |
| `manual` | a manual capture |

`trigger` is not part of `inventoryHash`, `routeKey` or the emission
de-duplication key, and it is never added to viewport semantic maps.

**Re-sampling** is on by default in exploration mode (it needs
`emitSceneInventory: true`) and catches what appears after an inventory
without a new capture: a control an interaction reveals (Blend's onboarding
Continue, shown once a row is picked), content that loads (a `FutureBuilder`,
a skeleton or a full-screen spinner replaced by content), and what a scroll
brings into view. Production captures (`emitSceneInventory: false`, the
default) run none of it: no watch, no frame callback, no timer and no extra
field. To turn it off in exploration, set `resampleSettledInventory: false` on
`TugboatReplayConfig`; route, tap, initial, resume, manual, gesture and
frame-tied scroll inventories are emitted either way.

The rules:

1. **Moments.** A re-sample is asked for by a moment: a tap or gesture whose
   inventory was built (the main case: controls revealed by interaction), the
   end of a scroll, and any inventory a capture builds, including one that
   finds nothing to list yet (a full-screen spinner). The next re-sample is
   labelled with the moment that asked for it (`tap`, `gesture`, `scroll`),
   else `settled`, and the label is used once. A programmatic scroll end
   does not replace a pending `tap` or `gesture` label (a tap that animates a
   `PageView`, a tap beside a running marquee). A re-sample is never taken on
   a rebuild or a frame as such.
2. **When.** One watch per route visit (route epoch) decides when, with the
   settled watch's frame rules. An armed watch parks one post-frame callback
   and holds no timer, so a page that draws no frame is never re-sampled. A
   drawn frame opens a window, 400 ms at first; a window with no frame in it
   means the page is quiet and it is re-sampled; frames in every window force
   a re-sample after 2 s of continuous activity, so content beside a spinner
   that never stops, or a control revealed under a looping animation, is
   still caught. A re-sample that finds nothing new doubles the window up to
   6.4 s; one that emits, or any new inventory a capture builds, resets it. A
   programmatic scroll end (an auto-scrolling marquee ends one every frame)
   only labels the next re-sample and arms the watch if it is not: it builds
   nothing and does not reset the back-off.
3. **Novelty.** Per route visit the SDK remembers the controls and content
   already sent, by canonical path with list positions collapsed (`[item:N]`
   becomes `[item]`, the normalisation of the structural route signature),
   and the states each was sent in: enabled or disabled. Every inventory a
   capture builds counts, whether it is emitted or an exact repeat of one
   already emitted this session. A re-sample is emitted only when it adds a
   path not yet sent in this visit, or lists a sent path in a state not yet
   sent (a button enabled). Content entries (images, large text) count, so
   loaded content replacing a skeleton or spinner is new when it adds paths
   the skeleton did not have. The SDK does not detect loading states: a
   skeleton that keeps the same controls in place and only changes how they
   look (not whether they are enabled) is not new.
   - **Pages of a `PageView` stay apart.** The page position of a `PageView`
     (the `[item:N]` after its own `Scrollable`, up to the next `Scrollable`)
     is not collapsed. Its pages are different screens under one route, and
     two pages built from one widget class (Blend's first and third
     onboarding pages are both `OnboardingGridPage`) would otherwise share
     every path, so a page reached by `nextPage` would never be new. Rows of
     a list inside a page collapse as usual.
   - **Exact repeats.** A re-sample whose de-duplication key and every
     entry's enabled state match an inventory already sent this session is
     not emitted. One that flips only a state keeps its
     fingerprints and so its de-duplication key (a disabled control has its
     enabled twin's fingerprint); it is emitted once per state. An emitted
     re-sample adds its key to the de-duplication set, so a later capture
     that builds the same content does not repeat it.
4. **Backstop.** At most 50 re-sampled inventories per route visit
   (`inventoryResampleCapPerVisit`). Novelty bounds a visit on its own; the
   cap only stops a page that keeps adding new kinds of controls for ever.
   It replaces the old cap of five settled inventories per route key per
   session, which starved screens whose pages share one route, such as an
   onboarding `PageView`. When it is reached the watch stops for that visit.
5. **Ending.** The watch ends on any visible route change, capture pause,
   lifecycle pause or hide, session end and dispose. It never ends on a timer.

**Positional inventories follow frames.** A scroll inventory is positional:
it records where the content is, and its job is to match a captured frame.
So during a scroll a scene inventory is built only when a frame is captured
for that moment (`captureScrollScreenshots` and its interval, and the
after-capture at the end of a scroll a pointer drives), and it is emitted only
when its content differs from the last inventory sent: a different
`inventoryHash`, element count, or a box that moved on a 2% grid. A scroll start and an update with no frame build none; a programmatic
scroll end (no frame) leaves its scene inventory to the re-sample. Every
captured frame keeps a matching inventory, sent then or earlier. The viewport
semantic map keeps its own scroll cadence.

**Known gaps.**

- A new list row built from the same template as a row already sent (a
  paginated list loading more of the same) is not new, because positions are
  collapsed; the rows reach an inventory with the next frame-tied scroll
  inventory or capture. Two template-identical pages of a `PageView` are
  kept apart (above), but two template-identical tabs of any other paging
  widget are not.
- A control revealed by a timer while an animation keeps running (a
  looping arrow) is caught by the forced check, up to 2 s late at first and
  up to 6.4 s late once the back-off has grown.
- Keeping a `PageView`'s page position costs an auto-advancing carousel one
  re-sample (`scroll`) per page it has not shown yet in the visit: a looping
  4-page carousel sends its first inventory and 3 more, then nothing; one
  with a large `itemCount` sends one per page move (15 in 30 s at a page
  every 2 s) until the backstop of 50 per visit.
- A layout change that adds no control (a box that grows, a loop between two
  layouts) is not new; a frame-tied scroll inventory still records new
  positions.

### What is and is not retained

The structural pipeline does not use or serialize arbitrary `Text`,
accessibility, tooltip, or icon-label strings as target identity. The opt-in
SwiftUI accessibility-tree identity (ADR 0010) reads traits and whether an
`accessibilityIdentifier` is set; it never reads labels or values, and never
sends the identifier's value.

Developer-authored identity strings can still be emitted:

- named routes;
- the `.tugboatTag(id)` / `TugboatTag.id` value in target fingerprint parts,
  plus its hash alias;
- the `.tugboatSubView(label)` / `TugboatSubView.label` value;
- widget type names or configured `widgetNames` replacements;
- canonical structural paths.

Bounds, pointer coordinates, scroll metrics, and masked screenshot pixels are
also capture data. Apps must treat tags, route names, and subview labels as
telemetry and avoid putting user data in them.

A gesture inside a `sensitive` region retains none of the target's identity, the
pointer coordinates or the scroll offsets (BLE-688, shared engine; see
[native capture contracts](../architecture/native-capture-contracts.md#gestures-inside-a-sensitive-region)).
It still records that a gesture happened, when, on which route, its press
duration and the frames around it.

### Schema 7: interactive coverage (#141)

Schema 7 is one bump for #137, #139 and #141. A fingerprint is still the hash
of `path` and `routeKey`. What moves, exhaustively:

- **Overlay paths (#139).** A control under `DisplayFeatureSubScreen`, a
  `ModalBarrier` or an `AnimatedModalBarrier` (sheets and dialogs) loses that
  segment's ordinal. Popup menus, dropdowns and custom `PopupRoute`s whose
  paths have no such segment do not move.
- **Route keys (#137, #141).** An anonymous sheet or dialog with a nameable
  class is keyed `sheet:<WidgetClass>` or `dialog:<WidgetClass>`. A `struct:`
  key is hashed over ordinal-free paths that include disabled controls and
  low-level controls of their own, so it moves for an anonymous dialog (its
  paths had `DisplayFeatureSubScreen#N`) and for an anonymous route with a
  disabled or low-level control. Every fingerprint on a route whose key moved moves. An
  anonymous page with only enabled schema 6 controls keeps its key.
- **Theme wrappers (#139).** Controls under a `ListTileTheme` or `SwitchTheme`
  move, including the `ListTileTheme` that `Drawer` and `ExpansionTile`
  insert. A later same-type sibling of a wrapped control is renumbered
  (`ListTile#0` becomes `ListTile#1`), and the wrapped control can take that
  sibling's schema 6 fingerprint.
- **Disabled controls (#141).** An `InkWell` without `onTap` keeps its path
  segment and is no longer a tap's identity, so a control inside one (a
  `Switch` trailing a `ListTile` with no callbacks) moves, and so does a
  control around one (a `GestureDetector` or `InkWell` with `onTap` around a
  `ListTile` with no callbacks, which now names the outer control). A disabled control takes its enabled twin's fingerprint, so
  a disabled `TextField` (schema 6: `.../TextField#0`) moves to its enabled
  path, and a production tap on a disabled control carries that fingerprint.

Nothing else moves: an enabled control on a named route, with no overlay host,
theme wrapper or bare `InkWell` above or inside it, keeps its schema 6
fingerprint, and so does its production tap.

- **Roles.** `Semantics` with `onTap` or `onLongPress`, a `Listener` with
  `onPointerUp`, and a `RawGestureDetector` with a `TapGestureRecognizer` or
  `LongPressGestureRecognizer` are low-level `button` roles. Such a widget is a
  control of its own only outside every control and around no schema 6 role:
  inside a control it is the control's plumbing, and around one (a pointer-up
  `Listener` around a button) it is a layer of that control, so neither adds an
  entry or a path segment. A control of its own gets a path for itself
  (`.../Semantics#0`) but is not a parent in any other path, so the content
  below it keeps its schema 6 path. As a list row it takes the row's
  `[item:N]` position instead and is the parent of the row's content. The `Listener` that `Navigator` builds and the
  dismiss `Semantics` of a `ModalBarrier` are never controls. A `MouseRegion`
  is never a role. Framework widgets that build a low-level role around no
  control are reported: a bottom sheet's drag handle, a `SelectionArea` around
  plain text.
- **Disabled controls** are listed with `enabled: false` and no tap action. They
  are never tap targets (`enabled != false` gates tap selection and the
  pathless snap), and exploration taps on them stay unresolved as before.
  For the controls tested (Material buttons, `IconButton`, `CupertinoButton`,
  `Checkbox`, `Switch`, `ActionChip`, `TextField`, `ListTile.enabled`; also
  probed: radios, sliders, `CupertinoSwitch`, `FilterChip`, toggle tiles),
  toggling it changes only `enabled` and `actions`: not its fingerprint, the
  fingerprints below it, or the route key.
- **Identity element.** As in schema 6, the identity of a hit is the innermost
  role on its path, scrollables included (a `TextField`'s inner scrollable).
  Schema 7 adds low-level controls of their own, and a `GestureDetector`
  without a tap inside a disabled control, which stands in for its enabled
  twin's tap detector. An `InkWell` or `InkResponse` without `onTap` is not an
  identity. When the hit cannot reach inside a disabled control (a disabled
  `TextField` ignores pointers), its identity is the innermost control below
  it if those form one chain of disabled controls and scrollables.
- **Controls under `ExcludeSemantics`.** An app that gives a button one
  semantics node of its own (`Semantics(label: ..., child: ExcludeSemantics(
  child: ElevatedButton(...)))`, Blend's `SemanticButton`) hides the button's
  subtree from the token map like any excluded subtree. A tap on it keeps the
  path of the nearest retained widget above the wrapper (the pointer-down
  fallback of 0.10.10), at `low` confidence, in both modes.
  - **Inside a scrollable, the hidden control names the tap** when the hit
    path shows it and its path is its own. On the path: the first
    `RenderExcludeSemantics` the token map recorded as a subtree root (one
    inside the hidden subtree, such as the button's own `Icon`, is looked
    past), and below it a chain of single children to the first role, a
    control that is not a scrollable, which the hit reaches. Its own path:
    every element from that root up to the retained widget whose path the
    tap takes (Blend's `PillButton`) has a single child and is no list
    container. Then the tap's `role`, `enabled`, `actions`, `widgetType` and
    box are the hidden control's instead of the scrollable's, in both modes,
    and when its `onPressed` animates the scrollable the pointer-down rule
    below keeps it. So Blend's onboarding Continue (in a `PageView`, under
    `Visibility` and `AnimatedOpacity`) is that button. Before, its tap took
    the `PageView`'s fingerprint, or in exploration a row that listed that
    fingerprint as an alias. The rule follows only the two chains, never the
    subtree, so production pays a few element visits for taps through such
    a wrapper inside a scrollable and nothing for others.
  - **Unchanged:** a hidden control with no enclosing control keeps the path
    above the wrapper and no role, as since 0.10.10. The tap still names the
    scrollable, as before, when the path is not the control's own (two
    hidden buttons in one row, list rows or `PageView` pages whose only
    retained widget is the scrollable's own, which would otherwise share one
    fingerprint), when a fork sits above the first hidden control (two
    buttons under one wrapper, a hidden list). A hidden control
    inside another control (an `InkWell` around the wrapper) keeps that
    control as its identity. No fingerprint, `routeKey` or `struct:`
    signature moves outside the case above.
  - **Exploration inventories** list the hidden control as an entry: its
    fingerprint and `canonicalPath` are what a tap at the control's centre
    resolves to, its `role`, `actions` and `enabled` are the control's, and
    `boundsNorm` is its paint box, so an exploration tap on it joins an
    inventory. It is left out when the excluded subtree hides no control or
    more than one (a scrollable is not the control; the controls in it
    count), when a tap at its centre does not reach it (it ignores pointers
    or is covered), when that tap resolves to another control, when two
    hidden controls or an existing entry share the fingerprint, and when
    other entries or other hidden controls sit under its path (a page or a
    section, not the button). A scrollable whose centre lands on the hidden
    control keeps its own entry, resolved as before this rule, so the
    control's entry keeps its own box. An inventory that lists such a
    control has a new `inventoryHash`.
- **Tag.** An inventory entry carries `tag` when an explicit `TugboatTag` sits
  at or above its element. It is the developer's id, not a `ValueKey`, and it is
  never hash input.
- **Not reported.** `hitTestBounds` is not reported, so inventory boxes are paint
  bounds. A `ListTile` with no callbacks is not listed: Flutter treats it as not
  interactive, not as disabled (`ListTile.enabled` is the disabled state). A
  pan-only `GestureDetector`, a `Listener` with only pointer-down, and a
  `Semantics` with a label but no tap action are not controls.
- **Aliases.** For one release an exploration inventory entry lists, in
  `aliases`, the schema 6 fingerprints of the same control, computed from a
  second, schema 6 walk of the same tree, whenever schema 6 reported that
  control. A schema 6 fingerprint is left out when it already names something
  else in the same inventory (an entry's fingerprint or layer alias) or when two
  entries claim it: a wrong alias is worse than none, and an alias must never
  redirect a tap to another control. `aliases` also lists the entry's layers
  (schema 7 structural paths), as before. Inventories are emitted again when
  only their aliases changed, so a sheet stacked on its own copy delivers its
  `DisplayFeatureSubScreen#1` fingerprints. Production taps neither carry nor
  use schema 6 aliases.
- **Overlay hosts (#139).** A sheet opened on top of another has the
  fingerprints of the same control as the sheet opened alone (schema 6 gave
  `DisplayFeatureSubScreen#0` and `#1`). Different sheet classes stay apart
  through their class segment and route key.
- **Theme wrappers (#139).** Only `ListTileTheme` and `SwitchTheme` are
  transparent (`_canonicalWrapperDenylist`): wrappers an app puts around its
  own controls, with no render object, reproduced as splitting one control
  into two schema 6 fingerprints. Themes the framework inserts itself
  (`IconButtonTheme` in an `AppBar` toolbar, a `ListTile` trailing slot or a
  popup menu) are always present, so they never split a fingerprint and stay
  in the path.
- **List positions (#139).** An entry whose canonical path has an `[item:N]`
  segment carries `positional: true`. The fingerprint names a position in a
  list, so another item at the same index, in another tab or state, shares it.
  No key value enters a path: `ValueKey` and `ObjectKey` values are never hash
  input.
- **Sheet and dialog route keys (#137).** The kind comes from the route's type
  name, so a sheet's own button still resolves to its sheet key after a
  navigating tap, and production and exploration taps compute the same key.
  The class is still found while transient overlay entries show above the
  route (a text selection toolbar and handles, also in an outer overlay or
  for a sheet on a nested navigator), when a toast shows in an app overlay
  above the `Navigator`, and when the app wraps the `Navigator` in its own
  widgets, so the key does not flip. A
  host-named route (`RouteSettings(name: ...)`) keeps its name, and an inline
  builder with no nameable class keeps the runtime type (sheet) or `struct:`
  key (dialog). A dialog whose builder returns a `Dialog` around one app class
  is keyed by that class (`dialog:CouponDialog`).
- **Known limits.** Two sheets or dialogs with no nameable class and the same
  structure still collide; name the class or pass `RouteSettings(name: ...)`. A
  custom `PopupRoute` cannot be told from its type name, so it keeps its
  `struct:` key. A disabled control whose inner controls fork (a disabled
  `TextField` with a suffix button) keeps its own path, so enabling it changes
  its fingerprint. Disabled twins that still differ, as in schema 6: an
  `InputChip` disabled by `isEnabled` (the role reads only its callbacks), a
  `CupertinoTextField` and a `SearchBar`. A pointer-up `Listener` or tap
  `Semantics` around a `ListTile` with no callbacks or around a scrollable is
  neither a control nor part of one. A `GestureDetector`, `InkWell`, `ListTile` or tap
  `Semantics` has no disabled state: with its callback `null` it is not a
  control, so toggling the callback adds or removes its entry and changes an
  anonymous route's `struct:` key (and every fingerprint on that route).
- **Golden.** `test/fingerprint_golden_test.dart` pins fingerprints, route keys,
  aliases and the schema version for a fixture tree. Any change to them fails
  that test: bump `tugboatFingerprintSchemaVersion` and update the golden in
  the same change.

## Screenshot pipeline

Screenshots are taken from the SDK `RepaintBoundary` at the configured pixel
ratio (default `0.75`). Optional `captureMaxWidth` / `captureMaxHeight` bounds
lower the effective ratio before readback while preserving aspect ratio; when
the rolling screenshot budget is degraded, `degradedCaptureScale` (default
`0.67`) lowers it again. This reduces both GPU readback dimensions and the raw
RGBA allocation rather than only shrinking the final JPEG. Before JPEG encoding
the SDK collects mask rectangles using the shared anchor resolver and applies
them as opaque fills on the RGBA buffer inside the encode isolate (avoiding a
second full-size GPU raster).

The default mask policy covers all rendered text, editable inputs, and images.
Hosts can select a stricter or narrower explicit mask policy. Evidence
capabilities never change the mask.

The public mask levels are `explicitOnly`, `allTextAndMedia`, `allText`,
`allTextExceptActionable`, `sensitiveInputsOnly`, and `nonAssetImagesOnly`.
The levels, the `TugboatSensitive` override and the rule that an adapter
that cannot place a mask masks more are defined once for every SDK in
[Privacy model](../architecture/native-capture-contracts.md#privacy-model).

Capture computes a 9x8 perceptual dHash from the masked RGBA buffer inside the
encode isolate and skips JPEG encoding when the Hamming distance to the
baseline hash is at most 2 bits (tolerating minor anti-alias shimmer). The
baseline is the hash of the frame that is actually referenced: a coalesced
candidate never replaces it, so small successive changes cannot drift away
from the recorded frame. The perceptual skip is offered only while the
capture's visible-structure signature matches the referenced frame's. The
signature is computed from the same frame-scoped token map as masking:
retained structural tokens, control role, enabled state, and value (toggles,
radios, chip selection, sliders), blocking-overlay presence, and rounded bounds of text, editable, and image boxes. It reads no
text or pixels and is never serialized. A structure change, such as masked
error text appearing, therefore always encodes a frame. SHA-256 content
hashing then deduplicates encoded frames with identical bytes. Capture requests are
serialized and compatible non-interaction requests can coalesce. When the
capture subtree's paint signature has not
changed since the last accepted frame (outer capture boundary paint generation
plus nested [RepaintBoundary] layer/picture identity), the controller skips the
entire GPU readback/encode path and reuses a compatible frame. Scroll metrics
are sampled independently from screenshots. In-motion visual checkpoints are
disabled by default and, when explicitly enabled, drop with
`capture_pressure_drop` rather than queue behind active screenshot work. A
pointer-linked scroll can request one fresh observation after an optional
`scrollEndCaptureDelay`; that idle wait runs outside the controller queue so it
does not block route or pointer settlement. Each other completed interaction
requests a post-interaction observation. A fresh route capture can satisfy it
without asserting that the interaction caused the route. `afterFrame` therefore
means "observed later," not "action result."

Pointer-down cancels a pending deferred scroll-end capture before Flutter sends
the next `ScrollStart`. The SDK keeps the completed scroll metrics and publishes
the old interaction without a stale after-frame. Tap-only target, inventory,
and viewport-semantic resolution runs at pointer-up. This keeps tap evidence
while removing that work from the scroll input path.

Pointer-down also keeps one plain hit test of the pressed point (no token-map
walk). With global pointer capture the SDK reads pointer-up after the app's tap
recognizer, and a recognizer that already won its arena runs `onTap` first. When
that handler pushes or pops a route, the Navigator absorbs pointers at once, so
a fresh hit test can no longer reach the old screen. When the pointer-up hit test
finds no actionable target with a canonical path, the target is resolved from
the kept pointer-down hit path instead. That path also wins when the fresh hit test
has no canonical path and the kept one has a path but no role, as for a control
whose button sits under `ExcludeSemantics`. A tap that already resolves is
unchanged, and fingerprints are the same element's fingerprints either way.

On the kept path, a hit entry that is capture chrome can still name its
control. A tap on a button's padding hits the button's own gesture `Listener`
first; skipping it would start the climb above the `GestureDetector` and land
on the `InkWell`, a layer the scene inventory lists only as an alias. The
fresh path folds that alias back to the inventory primary, but after a
navigating tap the inventory cannot see the old screen. So on the kept path a
chrome entry whose climb reaches an actionable, addressable control resolves to
that control, the same layer a glyph tap and the scene inventory report. This
does not apply when a control hidden under `ExcludeSemantics` names the hit
(its own rule above handles it), and the fresh path is unchanged.

A control that stays mounted while the app navigates (a persistent bottom bar
outside the `Navigator`) is not absorbed, so its pointer-up hit test succeeds
but runs under the destination route. When the route changed since pointer-down,
a usable pointer-down hit path therefore wins over the fresh hit test, and the
fingerprint belongs to the route the tap happened on. Exploration
mode resolves at pointer-down and has no such window.

A tap whose `onTap` starts an animated scroll (`PageController.nextPage` on a
page of grid tiles) makes that scrollable ignore pointers at once, so the
pointer-up hit test stops at the scrollable. When the fresh target is a
scrollable and the pointer-down hit path resolves to a control inside it (its
canonical path extends the scrollable's), the pressed control wins and is not
re-anchored to the inventory built at pointer-up, which sees the scrollable
over it. A tap on the scrollable itself, outside any control, keeps the
scrollable. This makes production taps agree with exploration ones, which
resolve at pointer-down; it reuses the kept hit path and the existing token
map, so production taps do no extra tree walk.

Mask fills, dHash, JPEG encoding, and content hashing run on a persistent
background isolate after a full-frame RGBA readback on the UI isolate. RGBA
bytes are packed into [TransferableTypedData] for the worker: packing still
copies once on the UI isolate, but the worker materializes the buffer without
a second full-frame copy (unlike a plain isolate/`compute` send). Platform
views, video textures, maps, and native overlays may be absent or incomplete
in repaint-boundary output.

### Capture stage clocks

The Dart clock names do not match processing stages. Native capture must emit
the stages in `docs/performance/cpu-capture-baseline.md`, not impersonate
these fields.

| Dart field | What it actually measures |
| --- | --- |
| `ScreenshotCaptureAttempt.frameWaitMicros` | Wait for a usable frame before readback |
| `ScreenshotCaptureResult.captureMicros` | `RenderRepaintBoundary.toImage` only |
| `ScreenshotCaptureResult.maskMicros` | Mask-rect collection and scale into pixel space. The opaque RGBA fill is not included. |
| `ScreenshotCaptureResult.encodeMicros` | `ui.Image.toByteData(rawRgba)` plus isolate mask fill, dHash, optional JPEG, and SHA-256 |
| `TugboatFrame.captureMicros` | Sum of frame wait + the three result clocks |
| `TugboatFrame.requestedBackend` / `resolvedBackend` | Closed backend names for the host request and the JPEG producer. `fallbackReason` is present only after a native-to-Flutter retry. |

Paint-generation reuse records zeros and skips GPU readback. A dHash skip
still performs readback, fill, and hash; JPEG and SHA-256 are omitted, but
`encodeMicros` still includes the work that ran.

`TugboatScreenshotBudgetTracker.record` accepts `encodedBytes` and discards
it. JPEG size is stored only as `TugboatFrame.byteLength`. Test ceilings for
the rolling budget live in
`sdks/flutter/packages/tugboat/benchmark/screenshot_budget_baseline.dart`; they are not
device-tier gates.

## Viewport semantics

`viewportSemanticMode` resolves with `emitViewportSemanticMap`:

| Mode | Engine | Emits map events | Debug logs |
| --- | --- | --- | --- |
| `off` | no | no | no |
| `tapResolutionOnly` | yes while enabled | no | no |
| `full` | yes | when capability is true | no |
| `fullWithDebugLogs` | yes | when capability is true | when capability is true |

The SDK holds a persistent Flutter `SemanticsHandle` only while semantic-map
emission is enabled. It can still build maps locally for tap resolution.
Emitted maps are bounded by
`viewportSemanticMapMaxNodes` (default `120`) and
`viewportSemanticMapMaxBytes` (default `48000`).

Scene inventory and viewport semantic maps are related but distinct:
inventories enumerate actionable structural controls; semantic maps add
viewport-level semantic resolution and scroll context. Tap resolution can use
semantics without emitting map events.

## Transport boundary

The controller fans evidence to the built-in HTTP sink configured by
`collector`, plus any registered custom sinks.

The sink hub isolates synchronous and asynchronous sink failures, including
failed futures from `start()` and `dispose()`. A factory whose `create()`
throws is skipped; the session and the other sinks still start. Capture
remains authoritative in memory. Public `TugboatCaptureSinkFactory` registration
is supported via `TugboatReplayConfig.sinkFactories`; the built-in HTTP sink
remains available through `collector`.

HTTP delivery queues remain process-local. See
[Collector integration](../integration/collector.md) for the wire behavior.

## Lifecycle

- `wrapApp` always mounts a lightweight activation gate (unless disabled).
- Session start waits for a non-zero repaint-boundary or media-query viewport.
- `paused` and `hidden` schedule a sink flush after 500 ms.
- `resumed` cancels a pending background flush.
- `detached` ends the session.
- Wrapper disposal/deactivation emits `session_end` once, asks sinks to end,
  then disposes them asynchronously.
- The HTTP sink flushes on batch size, periodically, and before session end.

## Verified implementation coverage

The package test suite covers deterministic fingerprints, list-length and
scroll stability, locale-independent structural item positions, tag
transparency, route separation, modal/visibility filtering, generated widget
names, actionable `InkWell` paths, dormant activation without rebuild,
screenshot mask defaults, route payloads, scroll/swipe attribution, schema-v10
JSON round trips and rejection of unsupported schema versions, semantic modes,
sink factories/mailboxes, health diagnostics, lifecycle ordering, retry bounds,
and stale session/frame protection.

These tests prove repository behavior; they do not replace validation on real,
obfuscated release builds or app-specific navigator/overlay structures.

## Remaining gaps and follow-ups

### 1. Release-build identity matrix

Continue exercising `--obfuscate`, nested navigators, platform views, and
overlay-heavy screens on representative devices. Obfuscated builds without
generated `widgetNames` must fail the compatibility gate rather than invent
cross-build equivalence. The `tugboat_build` package generates `widgetNames`
for an app's public widget classes; private, generic, and framework widgets
stay unnamed, so a generated map does not by itself close this gap.

### 2. Screenshot budget device baselines

Unit thresholds live in `benchmark/screenshot_budget_baseline.dart`. The default
rolling budget is 60 ms per 5 s window so eligible captures skip under load
sooner now that paint-generation / dHash coalesce replace the old post-capture
state-signature short circuit. Record multi-tier device measurements before
enabling more aggressive degradation in normal app capture.

### 3. Deferred capture surfaces

Native platform-view adapters, video texture capture, and iOS background upload
services remain out of scope.

### 5. Cross-build compatibility outside the SDK

The SDK correctly emits build metadata plus fingerprint schema version, but it
does not decide when two identities from different APKs are equivalent. The
enhancement/Atlas API should own lookup, confidence, and remap semantics without
weakening the SDK's build-scoped identity invariant.
