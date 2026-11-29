#!/usr/bin/env bash
# BLE-683: N cold launches of the RN example on an iOS simulator, each against a fresh collector run,
# driven by the XCUITest `testTapScript`; the output matches `run-matrix.sh` so `metrics.py` reads it.
# usage: run-matrix-ios.sh <label> <launches> <out-dir> <simulator-udid>
#   env: PORT (collector port, default 3000; the app must be built for it), SCRIPT (default tools/script-main.txt); the app must be built and installed for the simulator
#        (`xcodebuild build-for-testing`, see README); BUILD_DIR is its DerivedData path.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
label="$1"; n="$2"; out="$3"; udid="$4"
script="${SCRIPT:-$here/script-main.txt}"
pid=""
trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null || true' EXIT
for i in $(seq 1 "$n"); do
  run="$out/$label-$i"; rm -rf "$run"; mkdir -p "$run"
  python3 "$root/tool/dev/capture-collector/capture_collector.py" --port "${PORT:-3000}" --out "$run/collector" > "$run/collector.log" 2>&1 &
  pid=$!; sleep 1
  TEST_RUNNER_TUGBOAT_TAP_SCRIPT="$script" xcodebuild test-without-building \
    -workspace "$here/../ios/RnExample.xcworkspace" -scheme RnExample -configuration Release \
    -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "${BUILD_DIR:?set BUILD_DIR}" \
    -only-testing:RnExampleUITests/RnExampleUITests/testTapScript > "$run/xcodebuild.log" 2>&1 || echo "$label launch $i: xcodebuild exited non-zero, see $run/xcodebuild.log"
  kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
  grep -a '^STEP' "$run/xcodebuild.log" | cut -f2- > "$run/steps.tsv" || true
  echo "$label launch $i: $(wc -l < "$run/steps.tsv") steps, $(wc -l < "$run/collector/requests.jsonl") requests"
done
