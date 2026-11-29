# TugboatSessionEngine (portable session engine)

The CocoaPods version is `s.version` in `TugboatSessionEngine.podspec`, and it stays at
the last version published to trunk (0.1.1), which is older than the newest entry
here: entries newer than that are Android and React Native only (they compile the same
sources from the repository), and the trunk pod rejects the fields they add. This
changelog lists the engine rules every host gets.

## 0.1.2

Unreleased. Not on CocoaPods trunk (it turns read-only on 2 December 2026): 0.1.1 stays the last
`TugboatSessionEngine` pod. Android and the React Native package compile these sources from
the repository, so they get this change.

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
  `up`, before the gesture publishes, redacts all of it; the mark reaches the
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
