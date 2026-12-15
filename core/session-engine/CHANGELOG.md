# TugboatSessionEngine (portable session engine)

The CocoaPods version is `s.version` in `TugboatSessionEngine.podspec`, and it stays at
the last version published to trunk (0.1.1), which is older than the newest entry
here: entries newer than that are Android and React Native only (they compile the same
sources from the repository), and the trunk pod rejects the fields they add. This
changelog lists the engine rules every host gets.

## 0.1.2

No separate release: it ships compiled into `tugboat-android` 0.2.0, the Swift `Tugboat` 0.2.0 and
`@tugboat-ai/react-native` 0.0.20 (2026-12-15). Not on CocoaPods trunk (read-only since 2 December 2026): 0.1.1
stays the last `TugboatSessionEngine` pod.

- `evidence.error` records an `error` evidence event (BLE-651, ADR 0011). Input `{level, messages, exceptions
  [{type, value?, mechanism {type, handled}, stacktrace? {type: raw, raw}}], buildId?, properties?, atMonoUs?}`;
  data `{level, exceptions, buildId?, screen?, properties, capture {messages, truncated, droppedExceptions,
  droppedProperties}}`. The engine applies the limits: 10 exceptions, `type` 256 units, `value` 1024 units (or none
  under `messages: drop`), `mechanism.type` 64 units (`generic` when empty), raw stacks 128 lines then 16384 UTF-8
  bytes, `buildId` 128 units, properties under the `allow_all` parameter rules. `screen` is the visible route.
  `event.record` can no longer record type `error`. No host sends it yet, and none may until the collector accepts
  `error`. Fixtures `conformance/evidence/error/` (both runners), scenario `evidence-error`, collector fixture
  `generic-error`. `evidence-messages.md` section 6.
- A late navigator's first screens fold into the route change that showed them (BLE-934). A seed, or a
  `push` onto a stack the engine has not seen, with `parentNavigatorId` and `hostRouteInstanceId`, while a live
  change on that parent whose route instance is the host still waits for its route capture: the engine registers
  the stack and renames the waiting change to the navigator's top route (route and identity, `navigatorId`,
  `parentNavigatorId`, `routeInstanceId`, `stackRevision`, `overlayKind`, presentation, `routeStack`), keeping its
  navigation, `from*`, cause, route epoch and visual observation generation. The fact records nothing, runs no
  claim and starts no route epoch. A tap that opens a screen with a new nested navigator then records one
  `route_change`, named by the deepest screen it showed, instead of a second, uncaused first-screen `route_push`.
  A navigator so folded keeps folding its pushes while the change waits and names it (a stack that opens with a
  screen on top). A change already recorded, another host route, or any other navigator with a stack folds
  nothing. Route work keeps the
  navigator that started it as its key. Fixture `navigation-claim-tab-after-parent-screen` now folds its late
  profile seed; new fixtures `navigation-late-navigator-fold-waiting-change`, `-after-commit`, `-other-host`,
  `-tab-switch` and `-fold-deep-link`. `stateful-engine.md` section 8.1.
- Taps claim route changes across nested navigators (BLE-929, BLE-930). A navigation fact may carry
  `hostRouteInstanceId`, the route on the parent navigator that hosts its navigator (only with
  `parentNavigatorId`; `invalid_message` when empty or without a parent). A pointer-down stamps
  `origin.claim_navigator_id`, the deepest visible navigator: from the root, through the child whose host
  route is the current navigator's top, the most recently active one where several share a host (a seed
  dropped because its navigator has a stack counts as activity). `origin.route` and `navigation.visible`,
  the tap's capture context, are unchanged. A route change claims the tap when its navigator is that
  claim navigator or an ancestor of it; a descendant or a sibling is `navigator_mismatch`, as before for
  any other navigator. With no hosts the claim navigator is the visible navigator. Fixture
  `navigation-claim-navigator-mismatch` is now the sibling case; new fixtures
  `navigation-claim-child-to-parent`, `-tab-after-parent-screen`, `-tab-switch-from-tab`, `-tab-reset`,
  `-first-fact-in-report`, `-descendant-refused`, `-shared-host-stale-branch` and
  `navigation-host-route-invalid`. `stateful-engine.md` section 8.3.
- One `session_start` per session, and a navigator's first screens are recorded silently (BLE-928).
  A `session_start` seed may carry `silent: true`: it numbers its navigator and parent and replays
  its stack, so later facts on that navigator stack on it, but records no `route_change`, does not
  advance the route epoch or the visual observation generation, requests no capture, and leaves the
  visible route unchanged. After the session's first live navigation every seed is silent (it was
  dropped): a navigator that appears then is registered instead of being pushed. A seed for a
  navigator that already has a stack is still dropped. `silent` is rejected on any other kind and
  with `captureFrame`. Hosts send every session-start seed but the last (the end of the visible
  chain) silent, so a start with nested navigators records one `session_start`; React Native also
  seeds a late navigator silently, so its first screen is no longer a `route_push` that repeats the
  parent's route. New fixtures `navigation-session-start-nested-silent` and
  `navigation-late-navigator-silent-seed`; `navigation-session-start-invalid` gains two cases.
  Android Views and SwiftUI also seed a launch: a session that starts before any screen holds its
  first screens to the first frame and seeds them, one `session_start` (fixture
  `navigation-session-start-first-frame-seeds`).
  Flutter already records one `session_start` and is unchanged.
- Every `route_change` of a live navigation carries `causeOutcome`, the outcome of the claim that
  looked for its cause (BLE-927): `claimed`, `competing`, `navigator_mismatch`, `window_expired` or
  `none`. `window_expired` is new: no tap was eligible, but an unclaimed released tap of the session
  missed its claim window by no more than one more window (`claimWindowMs`), whether the sweep has
  expired it yet or not; it used to read as `none`. A `session_start` seed runs no claim and has no
  `causeOutcome`. The collector record copies it. Contract change:
  `TB_SESSION_ENGINE_SESSION_SCHEMA_VERSION` and `tb_session_engine_session_schema_version()` report
  `11`, and a contract that pins `sessionSchemaVersion` 10 is rejected with `contract_mismatch`. Every
  conformance fixture now pins 11, fixtures with a live `route_change` carry the field, five new
  `navigation-cause-outcome-*` fixtures pin `none`, `claimed`, `competing` and `window_expired`, and
  `navigation-claim-navigator-mismatch` pins `navigator_mismatch`. Hosts change nothing. Flutter's `tugboat`
  makes the same change (0.13.5).
- A `surface` fact with a new boundary generation (a rotation or a resize) asks for a forced
  `manual` capture at once while the app is in the foreground (BLE-625, change C23). Before, every
  frame was of the old generation until the next capture, so the first tap after a rotation had no
  `beforeFrame` and no `position`. The first report, a report that keeps the generation, and a
  report in the background ask for nothing. Hosts already send the fact; nothing changes in them.
  Engine-only (Flutter takes no such capture). New fixture
  `capture-surface-change-forced-capture`; `capture-surface-boundary-generation` re-pinned.
- Result frames (BLE-782), off by default (`interaction.resultFrames`). A network call that starts
  within `resultCauseWindowMs` (1000) after a pointer release, before the next pointer-down, is
  caused by that interaction: its `network_call` waits until the caused calls have been quiet for
  `resultQuietMs` (300), the engine asks for one capture with the new frame trigger `result`, and
  each held call is recorded with `relatedEventId` (the interaction) and `afterFrame` (the result
  frame). A pointer-down, a teardown, or a finish later than `resultMaxWaitMs` (10000) records it
  with `relatedEventId` only. New timer `result.quiet`. Contract change when turned on: a new frame
  trigger value and new envelope fields on `network_call`; nothing changes while it is off. Six new
  `result-frame-*` fixtures. Flutter's `tugboat` makes the same change (`captureResultFrames`).

- `TB_SESSION_ENGINE_FINGERPRINT_SCHEMA_VERSION` and `tb_session_engine_fingerprint_schema_version()`
  report `8` (BLE-757); the engine's hash is unchanged. The React Native path grammar ships under
  schema 8. A contract that pins `fingerprintSchemaVersion` 7 is now rejected with
  `contract_mismatch`, and the collector record carries 8. Every conformance fixture that pinned 7
  now pins 8 (the only change in them).
- `engine.dispose` makes one immediate attempt at a `session_end` that only a lifecycle `Retry-After`
  wait holds back (BLE-754), as Flutter 0.12.16 does. Before, the post queued behind the wait (at most
  `maxEndingRetryAfterMs`) and was lost if the host stopped first. The attempt is the first effect of
  the `engine.dispose` response, ignores the wait, has no answer deadline, is not retried and does
  not block dispose. Other queued events and frames are still dropped. Pinned by
  `delivery-dispose-held-session-end`.
- `evidence.networkCall` accepts `errorBodyDenyUrls`, `errorBodyUrls`, and `requestUrls`
  (BLE-623): the per-URL error-body rules of `tugboat_dio` 0.11.3, applied once in the engine so
  OkHttp, URLSession, Alamofire, and React Native match Flutter exactly: `host[/path]` globs, deny
  wins over allow, an allow list must allow every redirect hop, an unusable deny pattern drops
  every body. Additive: a message without the fields records what it did. Section 5 of
  [evidence-messages.md](docs/evidence-messages.md) is the spec; 27 `url-*` fixtures in
  `conformance/evidence/network_call/` pin it. Hosts send the raw percent-encoded path and the
  ASCII (punycode) host; the engine normalises the path once, as Dart's `hostAndPathOf` reads it
  (unreserved escapes decoded, dot segments resolved before runs of `/` collapse, `[` `]`
  encoded), so every host agrees. `conformance/url_path_vectors.json` pins raw URL to host and
  path for the engine, Dart, OkHttp and Swift.
- Gestures inside a sensitive region (BLE-688, a privacy contract change awaiting
  sign-off): `input.pointer` (`down`, `up`), `input.panZoom` (`start`, `end`) and a
  `scroll` `start` accept `sensitive: true`. The gesture's `interaction` keeps its
  event, time, `gesture`, `route`, `routeKey` and frames, adds `redaction:
  "sensitive"` (now a collector key) and records no target fingerprint, target
  anchor (one sent with the pointer is discarded), position, end position, delta or
  scale. A scroll of a marked scrollable records no offsets, scroll anchor or
  scroll samples (a sensitive pointer over an ordinary scrollable keeps the
  samples). A navigation that claims the gesture has no `causeTargetFingerprint`.
  The mark is sticky per multi-finger gesture: any contact's mark, on `down` or
  `up` (a repeated `down` for a pointer the gesture holds included), before the
  gesture publishes, redacts all of it; the mark reaches the
  gesture at once, so a lift, cancel, pause or session end all publish it
  redacted. A redacted tap's `routeKey` is the optional host-sent `routeKey` on
  the sensitive pointer fact (a non-empty string of at most 256 UTF-16 units,
  allowed only with `sensitive: true`; `panZoom` `start`/`end` and scroll `start`
  accept it too but record none), else the visible route; never the discarded
  anchor's key. Without it the fallback can differ in format from a plain tap's
  key on some SDKs (the contract lists them).
  `sensitive: null` is absent. `sensitive` on a pointer `move` or `cancel`, on a
  `panZoom` `update`, on a scroll `update`, `end` or `overscroll`, or a
  non-boolean, is `invalid_message`. The engine does nothing different until a
  host sends `sensitive`; no `interactionSchema`, session schema or fingerprint
  schema change.
- New conformance fixtures only (`interaction-sensitive-*`,
  `navigation-sensitive-tap-claims-push`, `navigation-sensitive-tap-host-route-key`, collector `interaction-sensitive-*`,
  `fingerprint/sensitive_hit`); no pinned fixture changed.

- A gesture's `payload.position` no longer needs a frame (BLE-743). At pointer-down, when the latest
  frame is not of the gesture's surface (the route-settle window after a navigation, where the new
  route's capture lands `transitionMs` plus the settle delay later) or there is none, and the engine
  knows the capture boundary rect, the position is the pointer point over that rect. Swipe, pan and
  zoom get `endPosition` and `delta` too. `beforeFrame` stays absent, and `afterFrame`, route,
  `targetFingerprint`, `routeKey` and publication order do not change. A point outside the rect, or a
  gesture before the engine knows a rect (no capture yet), still has no position; a frame of another
  boundary generation still reports none. Contract change: on every SDK a position may now appear
  without `beforeFrame`. Pinned fixture `navigation-publication-order` gained the position keys it now
  records; seven new `interaction-*` fixtures pin the window (tap, swipe, scroll, a 300 ms transition,
  before any frame, a boundary known with no frame at all, outside the boundary). Flutter's `tugboat` makes the same change.

## 0.1.1

The last `TugboatSessionEngine` release on CocoaPods trunk (trunk turns read-only on
2 December 2026). Changes since 0.1.0, all in `core/session-engine`:

- Tap press duration: `payload.pressDurationMs` on tap interactions (pointer-down to
  pointer-up on the engine clock), behind the new `capabilities.pressDuration` (off by
  default).
- `network_call` evidence matches Dart: the event is stamped at the finish of the call
  (before, at its start), and the method is upper-cased with Dart's table (generated
  from Dart, with a regeneration check), so a non-ASCII method is recorded as Dart
  records it (before, nothing was recorded) (BLE-630).
- Route removal: a removal that reveals no new route (the departing route is not the
  visible one, or a route the engine never saw, or an invisible route) still drops the
  routes it names from the navigator's stack, with no `route_change`. Before, the next
  push reported a stale `routeStack` and `stackRevision` (BLE-739).
- Documentation of the `onPress` / pointer-up order for React Native hosts (BLE-687).
- New conformance fixtures for the changes above; no change to existing fixtures'
  fingerprint, route key or inventory rules.

## 0.1.0

First release: the C ABI session engine behind the `Tugboat` pod (ADR 0009).
