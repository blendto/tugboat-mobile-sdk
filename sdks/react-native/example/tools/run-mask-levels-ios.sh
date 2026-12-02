#!/usr/bin/env bash
# BLE-781: the mask level lab on an iOS simulator, at each of the three levels.
# usage: run-mask-levels-ios.sh <app-bundle-id> <simulator-udid> <evidence-dir> [device label] [RN version]
#   The app must already be installed on the (booted) simulator and its JS served by Metro (Debug) or embedded.
#   env: PORT (collector port; the app's `src/tugboat.ts` URL, default 3000)
# Each level: a fresh collector, a cold launch with `-tugboatLevelLab 1 -tugboatMaskLevel <level>`, 20 s for
# the frames to arrive, then `maskcheck_levels.py` counts the colours of the last frame.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
bundle="$1"; udid="$2"; evidence="$3"; device="${4:-}"; rn="${5:-}"
port="${PORT:-3000}"
work="$(mktemp -d)"
pid=""
trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null || true; rm -rf "$work"' EXIT
rm -f "$evidence/results.json"
status=0
for level in allTextAndMedia allText sensitiveInputsOnly; do
  out="$work/$level"; mkdir -p "$out"
  python3 "$root/tool/dev/capture-collector/capture_collector.py" --port "$port" --out "$out" > "$work/$level.log" 2>&1 &
  pid=$!; sleep 1
  xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  xcrun simctl launch "$udid" "$bundle" -tugboatLevelLab 1 -tugboatMaskLevel "$level" -tugboatCollectorPort "$port" > /dev/null
  sleep 20
  xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=""
  python3 "$here/maskcheck_levels.py" --out "$out" --level "$level" --evidence "$evidence" --device "$device" --rn "$rn" || status=1
done
exit $status
