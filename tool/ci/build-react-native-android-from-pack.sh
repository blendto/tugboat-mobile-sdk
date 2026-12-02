#!/usr/bin/env bash
# Packs @tugboat-ai/react-native, installs the tarball into a fresh bare React Native 0.81 app
# (New Architecture) and builds the Android debug APK: the supported minimum (BLE-773, BLE-776).
# Until tugboat-android and tugboat-okhttp are on Maven Central, the app reads them from the
# repository's git-ignored .local-maven, which the caller must have filled first (the three
# publish tasks in sdks/react-native/README.md; react-native-android.yml does it).
#
#   bash tool/ci/build-react-native-android-from-pack.sh
#
# Needs Node, a JDK 17 and an Android SDK. RN_VERSION overrides the version (default 0.81.6).
# Set KEEP=1 to keep the scratch app.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
rn_version="${RN_VERSION:-0.81.6}"
work="$(mktemp -d "${TMPDIR:-/tmp}/tugboat-rn-android.XXXXXX")"
[[ "${KEEP:-}" == "1" ]] || trap 'rm -rf "$work"' EXIT
echo "Scratch directory: $work"

test -d "$root/.local-maven/com/gettugboat/sdk/tugboat-android" || {
  echo "::error::.local-maven has no tugboat-android: publish the Android SDKs there first."
  exit 1
}

echo "::group::npm pack"
(cd "$root/sdks/react-native" && npm pack --pack-destination "$work")
echo "::endgroup::"
tarball="$(ls "$work"/tugboat-ai-react-native-*.tgz)"

echo "::group::Create a bare React Native $rn_version app"
cd "$work"
npx --yes @react-native-community/cli@20.0.0 init Consumer --version "$rn_version" \
  --pm npm --skip-install --skip-git-init --install-pods false
cd Consumer
npm install --no-audit --no-fund
# The peer dependency is still react-native >=0.88 on main (lowered by the companion issue).
npm install --no-audit --no-fund --legacy-peer-deps "$tarball"
echo "::endgroup::"

actual="$(node -p "require('react-native/package.json').version")"
[[ "$actual" == "$rn_version" ]] || { echo "::error::Installed react-native $actual, expected $rn_version."; exit 1; }

echo "::group::Configure Gradle: New Architecture, in-repo SDKs"
grep -q '^newArchEnabled=true' android/gradle.properties || {
  echo "::error::The React Native $rn_version template does not enable the New Architecture."
  exit 1
}
cat >> android/build.gradle <<GRADLE

allprojects {
    repositories {
        maven { url = uri("$root/.local-maven") }
    }
}
GRADLE
echo "::endgroup::"

echo "::group::Gradle assembleDebug"
cd android
# One ABI keeps the native build short; the package's own code does not depend on it.
./gradlew --no-daemon -PreactNativeArchitectures=x86_64 :app:assembleDebug
echo "::endgroup::"

apk="app/build/outputs/apk/debug/app-debug.apk"
test -f "$apk" || { echo "::error::No debug APK at $apk."; exit 1; }
# (no `grep -q`: it exits early and pipefail turns unzip's SIGPIPE into a failure)
unzip -l "$apk" | grep "libtugboat_engine.so" >/dev/null || {
  echo "::error::The APK has no libtugboat_engine.so: the Tugboat Android SDK was not packaged."
  exit 1
}
./gradlew --stop >/dev/null 2>&1 || true
echo "Built a bare React Native $rn_version app from the packed tarball (Android debug)."
