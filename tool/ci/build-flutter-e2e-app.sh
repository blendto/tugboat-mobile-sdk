#!/usr/bin/env bash
# BLE-789: builds the Flutter example app ONCE for the end-to-end run (tool/ci/run-flutter-e2e.sh), from the
# in-repo SDK and native runtimes, never a published pin, with the local collector's URL compiled in
# (--dart-define=TUGBOAT_COLLECTOR_URL, see sdks/flutter/packages/tugboat/example/lib/e2e.dart).
#
#   bash tool/ci/build-flutter-e2e-app.sh android <out-dir>   -> <out-dir>/app-release.apk (x86_64 only: emulator on a Linux runner)
#   bash tool/ci/build-flutter-e2e-app.sh ios <out-dir>       -> <out-dir>/Runner.app.zip (arm64 simulator slice; `ditto` zip keeps symlinks)
#
# Android: a release (AOT) build. Needs Flutter, JDK 17, the Android SDK with NDK 28.2.13676358, CMake 3.22.1
# and platform 36 (the workflow installs them). The in-repo capture-runtime goes to the git-ignored
# .local-maven first (tool/ci/publish-android-runtime-local.sh), unless it is already there: the example's
# Gradle build resolves it only from there. The app reaches the collector at http://localhost:3000 through
# `adb reverse`; its network security config allows cleartext to localhost only.
# iOS: a DEBUG simulator build (Flutter has no release or profile build for the simulator); the in-repo runtime
# comes in through the example's Podfile. The simulator shares the Mac's network: http://127.0.0.1:3000.
# Needs Flutter, Xcode and CocoaPods.
set -euo pipefail

platform="${1:-}"; out="${2:-}"
case "$platform" in android | ios) ;; *) echo "usage: $0 <android|ios> <out-dir>" >&2; exit 2 ;; esac
[ -n "$out" ] || { echo "usage: $0 <android|ios> <out-dir>" >&2; exit 2; }
root="$(cd "$(dirname "$0")/../.." && pwd)"
example="$root/sdks/flutter/packages/tugboat/example"
mkdir -p "$out"; out="$(cd "$out" && pwd)"

echo "::group::flutter pub get (workspace)"
(cd "$root" && flutter pub get)
echo "::endgroup::"

if [ "$platform" = android ]; then
  version="$(sed -n 's/^VERSION_NAME=//p' "$root/platforms/android/gradle.properties")"
  aar="$root/.local-maven/com/gettugboat/sdk/capture-runtime/$version/capture-runtime-$version.aar"
  if [ ! -f "$aar" ]; then
    echo "::group::Publish the in-repo capture-runtime to .local-maven"
    bash "$root/tool/ci/publish-android-runtime-local.sh"
    echo "::endgroup::"
  fi
  echo "::group::flutter build apk --release (x86_64)"
  (cd "$example" && flutter build apk --release --target-platform android-x64 \
    --dart-define=TUGBOAT_COLLECTOR_URL=http://localhost:3000)
  echo "::endgroup::"
  cp "$example/build/app/outputs/flutter-apk/app-release.apk" "$out/app-release.apk"
  ls -l "$out/app-release.apk"
else
  echo "::group::flutter build ios --simulator --debug"
  (cd "$example" && flutter build ios --simulator --debug --no-codesign \
    --dart-define=TUGBOAT_COLLECTOR_URL=http://127.0.0.1:3000)
  echo "::endgroup::"
  app="$example/build/ios/iphonesimulator/Runner.app"
  [ -d "$app" ] || { echo "error: $app not found" >&2; exit 1; }
  ditto -c -k --keepParent "$app" "$out/Runner.app.zip"
  ls -l "$out/Runner.app.zip"
fi
