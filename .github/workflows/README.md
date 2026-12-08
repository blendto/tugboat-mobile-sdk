# CI

## One entry point and one required check

`ci.yml` runs on every push to a pull request, every push to `main`,
nightly at 02:00 UTC on `main`, and on demand. It has three parts:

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

The nightly run, manual runs and pull requests labelled `device-report` run
everything. Pushes to `main` run the whole quick tier but skip the device
tier, which takes 30–40 minutes of runner time plus macOS queueing; the
nightly run checks `main` with it every day. To run the device tier on `main`
now, use "Run workflow" on CI in the Actions tab. A new push to a pull
request cancels its previous run; runs on `main` are never cancelled.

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
requests the Android jobs run the parts the Flutter SDK uses; the iOS
simulator jobs (`apple-host.yml` and the iOS half of `device-suite.yml` and
`device-e2e.yml`) wait in the macOS runner queue, so they run on a pull
request only when it is labelled `device-report`. Nightly and on demand
everything runs in full. Pushes to `main` skip the device tier.

| Workflow | Flags | On pull requests | Nightly and on demand |
|---|---|---|---|
| `device-suite.yml` | Android: `android`, `flutter`. iOS: `ios`, `flutter` | The Flutter example on an Android emulator and an iOS simulator: feature checklist and capture benchmarks. The report is posted as a PR comment when both platforms ran | Both platforms; the report goes to the run summary |
| `android-runtime.yml` | `android`, `flutter` | `build-android-runtime.sh --runtime-only`: capture-runtime tests, capture-runtime-test unit tests and androidTest APK, release AAR, local Maven publish, `:sample:assembleDebug`; API dump; plugin compiled against the pinned and the in-repo runtime | Also `tugboat-android`, `tugboat-sample`, `tugboat-compose` and `tugboat-okhttp`, published adapters, AAR sizes |
| `android-runtime-device.yml` | `android` | `:capture-runtime-test` instrumented tests on API 26 and 34 emulators | Also `:tugboat-android` instrumented tests |
| `device-e2e.yml` | Platforms: `android`, `ios`, or both for an SDK change. SDKs: `flutter`, `rn`, or both for a platform change | Every SDK's sample app driven by its Maestro flow, with the local collector's output checked. One build job per SDK and OS; one test job per OS boots one emulator or simulator and runs each SDK's suite in turn, each with its own time limit and result (`tool/ci/run-device-e2e.sh`) | Every SDK on both platforms |
| `apple-host.yml` | `ios` | `TugboatCaptureRuntimeTests` on an iOS simulator | Also `swift build --target Tugboat`, every other test target, the SwiftUI sample build and its XCUITests, and TugboatAlamofire |

To run the iOS simulator jobs on a pull request, add the `device-report`
label. The device report PR comment is posted only when both platforms ran,
so it needs the label too.

**Full run: daily.** `ci.yml`'s schedule runs everything at 02:00 UTC on
`main`: the quick tier and the whole device tier, on Android and iOS. A
failed scheduled run is emailed to whoever last changed the schedule.

`device-suite.yml`, `android-runtime.yml` and `android-runtime-device.yml`
can also be called from other workflows (see the comment at the top of
`device-suite.yml` for the permissions a caller must grant).

Release tags run their own publish workflows (`publish*.yml`), outside
`ci.yml`.
