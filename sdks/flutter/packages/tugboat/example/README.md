# Tugboat example

Demo app and integration fixture for `package:tugboat`. It is not a separate
package. Run it from a clone of this repository:

```sh
cd sdks/flutter/packages/tugboat/example
flutter run
```

The example is a Dart workspace member (`resolution: workspace` in
`pubspec.yaml`), so `flutter run` needs the enclosing repo workspace. pub.dev
includes this folder with the hosted package for illustration; unpacking that
archive is not a standalone app.

## Nested navigators (go_router)

`lib/nested_nav_main.dart` is a second entry point: a go_router app with a
tab `ShellRoute`, one nested `ShellRoute` per tab, and a route pushed on the
root navigator, each navigator with its own Tugboat observer.
`lib/nested_nav_stateful_main.dart` is the same app on
`StatefulShellRoute.indexedStack`, with one observer per branch. They are
the Flutter samples of the nested navigator walk
([`tool/dev/nested-nav-walk`](../../../../../tool/dev/nested-nav-walk/README.md)):

```sh
flutter run -t lib/nested_nav_main.dart --dart-define=TUGBOAT_COLLECTOR_URL=http://localhost:3000
```

Both stay out of the published package (`lib/.pubignore`).

## SDK integration smoke test

Boot an Android emulator or iOS simulator, then run these commands from the
example directory:

```sh
flutter devices
flutter test -d <device-id> integration_test/capture_smoke_test.dart
```

The test launches a small Flutter fixture and checks the evidence delivered to
an in-memory sink. It covers named navigation, scene inventory, repeatable tap
fingerprints, and privacy masking in a real encoded frame. No collector is
required. It also runs on the host in the package tests. The device suite
workflow (`.github/workflows/device-suite.yml`) runs the per-feature
checklist and the capture benchmarks on both platforms. CI runs it on pull
requests that touch the Flutter, Android or iOS code (`.github/file-filters.yml`),
and it can be run by hand from the Actions tab.

A Maestro flow drives the example on an Android emulator and an iOS simulator
and checks what the SDK sent to a local collector: see `e2e/README.md`
(`.github/workflows/device-e2e.yml`).

The example always builds against the native runtimes in this repo, not the
published ones. iOS compiles `TugboatCaptureRuntime` from source through the
Podfile. Android resolves `capture-runtime` from the repo's `.local-maven`;
build it first, and again after changing `platforms/android/capture-runtime`:

```sh
bash tool/ci/publish-android-runtime-local.sh
```
