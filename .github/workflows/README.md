# CI

## One entry point and one required check

`ci.yml` runs on every push to a pull request, every push to `main`, and on
demand. It has three parts:

1. **`Detect changes`** lists the pull request's changed files and matches
   them against [`../file-filters.yml`](../file-filters.yml) with
   `tool/ci/detect-changes.py`. Each area sets one flag: `core`,
   `conformance`, `android`, `ios`, `flutter`, `rn` and `ci`.
2. **The test workflows** below are called only when their flags are on. A
   workflow that is not needed shows as skipped.
3. **`CI gate`** always runs. It fails only when a job it needs failed or
   was cancelled; skipped jobs count as passes. It is the only check meant to
   be required in branch protection (an admin setting, not changed from CI).

The filters fail open, so a change is never left untested by accident:

- A changed file that matches no area runs everything.
- A change under `ci` (`.github/`, `tool/ci/`) runs everything.
- A change under `core` or `conformance` runs every platform.
- `docs` (Markdown, `docs/`, `skills/`) runs nothing by itself.

Pushes to `main`, manual runs and pull requests labelled `device-report` run
everything. A new push to a pull request cancels its previous run; runs on
`main` are never cancelled.

When a workflow starts reading files outside its areas, add them to
`file-filters.yml`, not to the workflow. The test workflows have no
`pull_request` or `paths:` triggers of their own; they keep
`workflow_dispatch` for manual runs.

## What runs on which flags

**Quick tier.**

| Workflow | Flags | What it checks |
|---|---|---|
| `version-bump-check.yml` | every pull request | Version policy, API surfaces, pins, license |
| `image-core.yml` | `core`, `conformance` | C++ image core and session engine with ASan/UBSan, short fuzz runs |
| `flutter-adapter.yml` | `flutter` | Format, analyze, Pigeon outputs, package tests, pub publish dry-run |
| `apple-runtime.yml` | `ios` | `pod lib lint` of TugboatCaptureRuntime |
| `android-sdk-unit-tests.yml` | `android` | `:tugboat-android:testDebugUnitTest` (JVM unit tests, Robolectric; BLE-758) |
| `react-native-android.yml` | `rn`, `android` | Bare RN 0.81 and Expo 54 Android apps from the packed tarball |
| `e2e-verifier.yml` | `flutter`, `rn` | Unit tests of the end-to-end collector verifier against its fixtures (Ubuntu, seconds) |
| `react-native-ios.yml` | `rn`, `ios` | Bare and Expo iOS simulator builds from the packed tarball, Swift route fixture, JS tests, RN Android unit tests |

**Device tier.** Emulators, simulators and native runtime builds. On pull
requests they run the parts the Flutter SDK uses; on `main`, on demand and
nightly they run in full.

| Workflow | Flags | On pull requests | Also on main, on demand and nightly |
|---|---|---|---|
| `device-suite.yml` | Android: `android`, `flutter`. iOS: `ios`, `flutter` | The Flutter example on an Android emulator and an iOS simulator: feature checklist and capture benchmarks. The report is posted as a PR comment when both platforms ran | Same (nightly: Android only) |
| `android-runtime.yml` | `android`, `flutter` | `build-android-runtime.sh --runtime-only`: capture-runtime tests, capture-runtime-test unit tests and androidTest APK, release AAR, local Maven publish, `:sample:assembleDebug`; API dump; plugin compiled against the pinned and the in-repo runtime | Also `tugboat-android`, `tugboat-sample`, `tugboat-compose` and `tugboat-okhttp`, published adapters, AAR sizes |
| `android-runtime-device.yml` | `android` | `:capture-runtime-test` instrumented tests on API 26 and 34 emulators | Also `:tugboat-android` instrumented tests |
| `device-e2e.yml` | Platforms: `android`, `ios`, or both for an SDK change. SDKs: `flutter`, `rn`, or both for a platform change | Every SDK's sample app driven by its Maestro flow, with the local collector's output checked. One build job per SDK and OS; one test job per OS boots one emulator or simulator and runs each SDK's suite in turn, each with its own time limit and result (`tool/ci/run-device-e2e.sh`) | Same (nightly: Android only) |
| `apple-host.yml` | `ios` | `TugboatCaptureRuntimeTests` on an iOS simulator | Also `swift build --target Tugboat`, every other test target, the SwiftUI sample build and its XCUITests, and TugboatAlamofire |

If the iOS simulator jobs make pull requests too slow, move them back behind
the `device-report` label in `ci.yml`.

**Full tier: daily.** `nightly.yml` runs at 02:00 UTC on `main`, Android only
for now: `device-suite.yml` (Android), `device-e2e.yml` (Android), `android-runtime.yml` and
`android-runtime-device.yml`, all in full.

`device-suite.yml`, `android-runtime.yml` and `android-runtime-device.yml`
can also be called from other workflows (see the comment at the top of
`device-suite.yml` for the permissions a caller must grant).

Not yet behind `ci.yml`: `react-native-e2e.yml` and `flutter-e2e.yml` (the
Maestro end-to-end flows, on the `device-report` label, on demand and
nightly) and `e2e-verifier.yml` (their verifier's unit tests, on its own
paths). They move into `ci.yml` with the device end-to-end job (BLE-788).

Release tags run their own publish workflows (`publish*.yml`), outside
`ci.yml`.
