#!/usr/bin/env bash
# BLE-697: builds the React Native sample app ONCE for the end-to-end run (tool/ci/run-rn-e2e.sh):
# a Release build with the JS bundle embedded (no Metro), from the in-repo SDKs, never a published pin.
#
#   bash tool/ci/build-rn-e2e-app.sh android <out-dir>   -> <out-dir>/app-release.apk  (x86_64 only: emulator on a Linux runner)
#   bash tool/ci/build-rn-e2e-app.sh ios <out-dir>       -> <out-dir>/RnExample.app.zip (arm64 simulator slice; `ditto` zip keeps symlinks)
#
# Android needs JDK 17, Node, the Android SDK with NDK 28.2.13676358, CMake 3.22.1 and platform 36 (the workflow
# installs them). iOS needs Xcode, Node and CocoaPods. A Release build allows cleartext only to localhost,
# which is where the collector is (adb reverse on Android, the shared network on the simulator).
set -euo pipefail

platform="${1:-}"; out="${2:-}"
case "$platform" in android | ios) ;; *) echo "usage: $0 <android|ios> <out-dir>" >&2; exit 2 ;; esac
[ -n "$out" ] || { echo "usage: $0 <android|ios> <out-dir>" >&2; exit 2; }
root="$(cd "$(dirname "$0")/../.." && pwd)"
example="$root/sdks/react-native/example"
mkdir -p "$out"; out="$(cd "$out" && pwd)"

echo "::group::npm ci (example app)"
(cd "$example" && npm ci --no-audit --no-fund)
echo "::endgroup::"

if [ "$platform" = android ]; then
  # tugboat-android is not on Maven Central at the version the library wants: it comes from the
  # git-ignored .local-maven (sdks/react-native/README.md).
  echo "::group::Publish the in-repo Android SDKs to .local-maven"
  (cd "$root/platforms/android" && ./gradlew --no-daemon \
    :capture-runtime:publishAllPublicationsToLocalCaptureRepository \
    :tugboat-android:publishAllPublicationsToLocalCaptureRepository \
    :tugboat-okhttp:publishAllPublicationsToLocalCaptureRepository)
  echo "::endgroup::"
  echo "::group::assembleRelease (x86_64)"
  (cd "$example/android" && ./gradlew --no-daemon -PreactNativeArchitectures=x86_64 :app:assembleRelease)
  echo "::endgroup::"
  cp "$example/android/app/build/outputs/apk/release/app-release.apk" "$out/app-release.apk"
  ls -l "$out/app-release.apk"
else
  echo "::group::pod install"
  (cd "$example/ios" && pod install)
  echo "::endgroup::"
  echo "::group::xcodebuild (Release, iOS Simulator)"
  xcodebuild -workspace "$example/ios/RnExample.xcworkspace" -scheme RnExample -configuration Release \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath "$out/dd" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
  echo "::endgroup::"
  app="$out/dd/Build/Products/Release-iphonesimulator/RnExample.app"
  [ -d "$app" ] || { echo "error: $app not found" >&2; exit 1; }
  # The embedded bundle must be there: a Release build without it would wait for Metro.
  [ -f "$app/main.jsbundle" ] || { echo "error: $app/main.jsbundle missing" >&2; exit 1; }
  ditto -c -k --keepParent "$app" "$out/RnExample.app.zip"
  rm -rf "$out/dd"
  ls -l "$out/RnExample.app.zip"
fi
