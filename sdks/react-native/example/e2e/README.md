# End-to-end flows (Maestro)

`shop-flow.yaml` drives the sample app through the shop flow on an Android emulator or an iOS
simulator: cold launch, Catalog (tabs, chips, view toggle, add to cart, swipes), Cart (quantity, promo
code typed), Shipping (typed fields), Payment (a `Sensitive` card field typed), rotate (Android only: the
iPhone build is portrait only), then background and foreground. Every target is a `testID` (`id:` in
Maestro), so the one file runs on both OSes. Do not rename a `testID` the flow uses without changing the
flow. The tap identity gate (`../tools/gate.py`) is not affected: this flow adds no `testID` and
`STRIP_TESTID` still strips them all.

What the SDK sent is then checked with `tool/ci/verify-collector-run.py` (sessions, events, taps, scrolls,
route changes, background and foreground, frames, fingerprints).

## In CI

`.github/workflows/device-e2e.yml`, shared with the Flutter example: a build job per SDK and OS (release APK
for x86_64, Release simulator `.app`, both with the JS bundle embedded) uploads the app; one test job per OS
downloads every SDK's app, installs the pinned Maestro (`tool/ci/install-maestro.sh`, version and SHA-256 in
that file) and runs each SDK's suite in turn (`tool/ci/run-device-e2e.sh`, which calls
`tool/ci/run-rn-e2e.sh` for this app). `ci.yml` runs it on pull requests that touch the React Native SDK, the
native platforms or the engine (Android only, unless the PR has the `device-report` label), nightly on main
(Android and iOS) and from the Actions tab. Each
test job uploads `e2e-<os>`, with `rn/` holding `collector/requests.jsonl` and `frames/`,
`maestro-report.xml`, `maestro/` (screenshots and Maestro's own logs), `maestro.log`, `verify.txt`.

## Locally

Build the app (`tool/ci/build-rn-e2e-app.sh android|ios <out>`), boot an emulator or simulator, install
[Maestro](https://maestro.mobile.dev) yourself, then:

```sh
bash tool/ci/run-rn-e2e.sh android --app <out>/app-release.apk --out /tmp/rn-e2e
bash tool/ci/run-rn-e2e.sh ios --app <path>/RnExample.app --out /tmp/rn-e2e   # port 3000 must be free
```

Android reaches the collector through `adb reverse tcp:3000 tcp:<port>`; the iOS simulator uses
`127.0.0.1:3000`. To look at a run afterwards:
`python3 tool/dev/capture-collector/capture_collector.py summarise /tmp/rn-e2e/collector`.

The verifier has its own test: `python3 tool/ci/test_verify_collector_run.py` (CI: `e2e-verifier.yml`, a short Ubuntu job).

## Not covered yet

Native Android, native iOS and Flutter flows (follow-ups); network evidence; a real device farm run.
