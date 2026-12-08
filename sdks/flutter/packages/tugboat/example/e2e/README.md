# End-to-end flow (Maestro)

`flutter-shop-flow.yaml` drives the example app through the shop flow on an Android emulator or an iOS
simulator: cold launch, Catalog (tab, filter chip, list and grid view, add to
cart, rotate on Android), Cart (quantity, promo button), Shipping (typed fields), Payment (a
`tugboatSensitive` card field typed), then background and foreground. Flutter has no `testID`, so every
target is a `Semantics(identifier:)` (Maestro `id:`; it is the Android resource-id and the iOS
`accessibilityIdentifier`), and the one file runs on both OSes.

## Identifiers

`lib/e2e.dart` has `.e2eId('screen-control')`, a one-line suffix that wraps a single control in
`MergeSemantics(Semantics(identifier: ...))`. The merge puts the identifier on the same node as the
control's label and tap action; a bare `Semantics` would put it on a label-less parent of a Material
button, which iOS does not expose as an element. Flutter builds no semantics tree unless an
accessibility service or an automation driver is running, so the ids cost nothing in a normal run.

Do not rename an id the flow uses without changing the flow. `test/e2e_ids_test.dart` (run with
`flutter test` in the example) fails when an id of the flow is missing on its screen, is on two nodes, or
the identified node lost its label or tap action. Taps on the example's controls may resolve to different fingerprints than in earlier builds (the SDK does not
promise cross-build stability); nothing in the repo pins them. Existing tests and the device suite
(`device-suite.yml`) find controls by text, tooltip or key, not by these ids.

The flow scrolls with coordinate swipes, not `scrollUntilVisible`: Flutter builds the semantics of a list
item only when it is near the screen, so a lazily built item that is far off screen has no node to find.

## What the app sends where

A scripted run needs the app to talk to the local capture collector. `--dart-define=TUGBOAT_COLLECTOR_URL=<url>`
(see `lib/main.dart`, `lib/e2e.dart`) enables capture and builds the collector configuration from the real
host, like a production app (placeholder API key; the local collector does not check it). Without the define
the example is unchanged. Android reaches the collector at `http://localhost:3000` through
`adb reverse tcp:3000 tcp:<port>`; `android/app/src/main/res/xml/network_security_config.xml` allows cleartext
to `localhost` only. The iOS simulator shares the Mac's network, so the build uses `http://127.0.0.1:3000`.

## What is checked

`tool/ci/verify-collector-run.py --profile flutter` runs after the flow (the React Native flow uses the
default profile): the shared checks (sessions, event ids and times, taps with fingerprints, scrolls, route
changes, background and foreground, uploaded and masked frames), plus what the Flutter SDK's collector mapper
sends: `stream`, `enrichmentCandidate`, `interactionSchema` and `routeChangeSchema`, Navigator route paths
(`/catalog`, `/cart`, `/shipping`, `/payment`) with `fromRoute`, `appInfo.packageName`, and frame `trigger`
and `resolvedBackend`. It also fails if the card number the flow typed (`4242424242424242`) is anywhere in what
was sent. An event posted again unchanged is a retry, not a duplicate (the SDK keeps a batch it got no
response for and sends it again, so delivery is at least once; on the iOS simulator the batch in flight when the
app goes to the background was sent twice, 50 s apart); the same id with other content still fails. The
profile has its own test and a fixture (`python3 tool/ci/test_verify_collector_run.py`).

## In CI

`.github/workflows/device-e2e.yml`, shared with the React Native example: a build job per SDK and OS
(`tool/ci/build-flutter-e2e-app.sh`: a release APK for x86_64, a debug simulator `.app` because Flutter has no
release build for the simulator; both from the in-repo SDK and runtimes, like the device suite) uploads the
app; one test job per OS downloads every SDK's app, installs the pinned Maestro (`tool/ci/install-maestro.sh`)
and runs each SDK's suite in turn (`tool/ci/run-device-e2e.sh`, which calls `tool/ci/run-flutter-e2e.sh`, a
thin wrapper over `tool/ci/run-rn-e2e.sh`). `ci.yml` runs it on pull requests that touch the Flutter SDK, the
native platforms or the engine (Android only, unless the PR has the `device-report` label), nightly on main
(Android and iOS) and from the Actions tab. Each
test job uploads `e2e-<os>`, with `flutter/` holding `collector/requests.jsonl` and `frames/`,
`maestro-report.xml`, `maestro/` (screenshots and Maestro's logs), `maestro.log`, `verify.txt`.

## Locally

Build the app (`bash tool/ci/build-flutter-e2e-app.sh android|ios <out>`), boot an emulator or simulator,
install [Maestro](https://maestro.mobile.dev) yourself, then:

```sh
bash tool/ci/run-flutter-e2e.sh android --app <out>/app-release.apk --out /tmp/flutter-e2e
bash tool/ci/run-flutter-e2e.sh ios --app <path>/Runner.app --out /tmp/flutter-e2e   # port 3000 must be free
```

To look at a run afterwards:
`python3 tool/dev/capture-collector/capture_collector.py summarise /tmp/flutter-e2e/collector`.
