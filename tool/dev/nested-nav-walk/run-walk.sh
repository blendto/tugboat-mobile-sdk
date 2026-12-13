#!/usr/bin/env bash
# Runs one nested navigator walk (BLE-926) and measures it.
#
#   tool/dev/nested-nav-walk/run-walk.sh <android-views|flutter|flutter-stateful|swiftui> <out-dir>
#
# Starts the local capture collector (tool/dev/capture-collector) on
# $PORT (default 3917) writing to <out-dir>, builds and installs the sample,
# drives the fixed walk (Maestro on Android, XCUITest on iOS), stops the
# collector and prints analyze_walk.py's table.
#
# Environment:
#   PORT            collector port (default 3917)
#   ANDROID_SERIAL  adb device for android-views and flutter (default: adb's only device)
#   IOS_DEVICE      xcodebuild destination id for swiftui (a simulator or a phone UDID)
#   IOS_TEAM        development team for a physical iPhone (e.g. 3SS5C8R5M3)
#   COLLECTOR_HOST  the URL host the iPhone uses (default 127.0.0.1; a phone needs the Mac's LAN IP)
#   SKIP_BUILD=1    reuse the installed app (Android) or the last build (iOS)
set -euo pipefail

sample=${1:?sample: android-views, flutter, flutter-stateful or swiftui}
out=$(mkdir -p "${2:?out dir}" && cd "$2" && pwd)
port=${PORT:-3917}
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)

python3 "$repo/tool/dev/capture-collector/capture_collector.py" serve --host 0.0.0.0 --port "$port" --out "$out" >"$out/collector.log" 2>&1 &
collector=$!
trap 'kill $collector 2>/dev/null || true' EXIT
for _ in $(seq 1 50); do curl -sf "http://127.0.0.1:$port/health" >/dev/null && break; sleep 0.2; done

case "$sample" in
  android-views)
    adb reverse --remove "tcp:$port" 2>/dev/null || true  # a stale tunnel can refuse connections
    adb reverse "tcp:$port" "tcp:$port"
    if [[ -z "${SKIP_BUILD:-}" ]]; then
      (cd "$repo/platforms/android" && ./gradlew -q :tugboat-sample:installDebug \
        "-Ptugboat.collectorUrl=http://localhost:$port")
    fi
    adb shell pm clear com.tugboat.sample >/dev/null
    adb shell am start -W -n com.tugboat.sample/.NestedNavActivity >/dev/null
    maestro ${ANDROID_SERIAL:+--device "$ANDROID_SERIAL"} test "$here/android-views.yaml"
    ;;
  flutter|flutter-stateful)
    adb reverse --remove "tcp:$port" 2>/dev/null || true  # a stale tunnel can refuse connections
    adb reverse "tcp:$port" "tcp:$port"
    example="$repo/sdks/flutter/packages/tugboat/example"
    entry=lib/nested_nav_main.dart
    [[ "$sample" == flutter-stateful ]] && entry=lib/nested_nav_stateful_main.dart
    if [[ -z "${SKIP_BUILD:-}" ]]; then
      (cd "$example" && flutter build apk --debug -t "$entry" \
        "--dart-define=TUGBOAT_COLLECTOR_URL=http://localhost:$port")
      adb install -r "$example/build/app/outputs/flutter-apk/app-debug.apk" >/dev/null
    fi
    adb shell pm clear com.example.example >/dev/null
    maestro ${ANDROID_SERIAL:+--device "$ANDROID_SERIAL"} test "$here/$sample.yaml"
    ;;
  swiftui)
    device=${IOS_DEVICE:?IOS_DEVICE: a simulator id or a phone UDID}
    project="$repo/platforms/apple/Samples/TugboatSwiftUISample"
    derived="$out/DerivedData"
    signing=()
    [[ -n "${IOS_TEAM:-}" ]] && signing=(-allowProvisioningUpdates "DEVELOPMENT_TEAM=$IOS_TEAM" CODE_SIGN_STYLE=Automatic)
    (cd "$project" && xcodegen generate -q)
    if [[ -z "${SKIP_BUILD:-}" ]]; then
      xcodebuild build-for-testing -quiet -project "$project/TugboatSwiftUISample.xcodeproj" \
        -scheme TugboatSwiftUISample -destination "id=$device" -derivedDataPath "$derived" ${signing[@]+"${signing[@]}"}
    fi
    xcrun simctl uninstall "$device" com.gettugboat.sample.swiftui 2>/dev/null || true
    TEST_RUNNER_TUGBOAT_NESTED_NAV_WALK=1 \
    TEST_RUNNER_TUGBOAT_COLLECTOR_URL="http://${COLLECTOR_HOST:-127.0.0.1}:$port" \
      xcodebuild test-without-building -project "$project/TugboatSwiftUISample.xcodeproj" \
        -scheme TugboatSwiftUISample -destination "id=$device" -derivedDataPath "$derived" \
        -only-testing:TugboatSwiftUISampleUITests/NestedNavWalkUITests
    ;;
  *)
    echo "unknown sample: $sample" >&2
    exit 2
    ;;
esac

sleep 5
kill $collector 2>/dev/null || true
# Exits non-zero when the walk is invalid (a tap missing, extra, or on the wrong button).
python3 "$here/analyze_walk.py" "$sample" "$out" | tee "$out/baseline.md"
exit "${PIPESTATUS[0]}"
