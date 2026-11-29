#!/usr/bin/env bash
# Binary-compatibility check (BLE-623 review): the published tugboat-okhttp
# AARs must still resolve against this tree's tugboat-android classes, because
# an app can bump tugboat-android alone. Downloads the AARs from Maven Central
# (versions: $PUBLISHED_OKHTTP_VERSIONS, default "0.1.0 0.1.1"), builds the
# tugboat-android classes jar, and runs check-android-published-adapters.py.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
versions="${PUBLISHED_OKHTTP_VERSIONS:-0.1.0 0.1.1}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

(cd "$root/platforms/android" && ./gradlew --no-daemon -q :tugboat-android:bundleLibRuntimeToJarDebug)
jar="$(find "$root/platforms/android/tugboat-android/build/intermediates/runtime_library_classes_jar/debug" -name classes.jar | head -1)"

aars=()
for version in $versions; do
  aar="$work/tugboat-okhttp-$version.aar"
  curl -sfL -o "$aar" \
    "https://repo1.maven.org/maven2/com/gettugboat/sdk/tugboat-okhttp/$version/tugboat-okhttp-$version.aar"
  aars+=("$aar")
done

python3 -I "$root/tool/ci/check-android-published-adapters.py" "$jar" "${aars[@]}"
