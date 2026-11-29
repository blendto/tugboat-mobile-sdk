# TugboatSessionEngine (portable session engine)

The CocoaPods version is `s.version` in `TugboatSessionEngine.podspec`; the newest
entry here must match it. Android and the React Native package compile the same
sources from the repository, so this changelog lists the engine rules every host
gets.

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
