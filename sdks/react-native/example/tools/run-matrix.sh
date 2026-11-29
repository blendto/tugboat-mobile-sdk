#!/usr/bin/env bash
# BLE-726: N cold launches of one installed build, each against a fresh collector run.
# usage: [PORT=3000] run-matrix.sh <label> <launches> <out-dir>   (device lock first; adb reverse tcp:3000 tcp:$PORT; PORT is the host port when 3000 is taken)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
label="$1"; n="$2"; out="$3"
pid=""
trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null || true' EXIT  # also when adbdrive.py fails (set -e)
for i in $(seq 1 "$n"); do
  run="$out/$label-$i"; rm -rf "$run"; mkdir -p "$run"
  python3 "$root/tool/dev/capture-collector/capture_collector.py" --port "${PORT:-3000}" --out "$run/collector" > "$run/collector.log" 2>&1 &
  pid=$!; sleep 1
  python3 "$here/adbdrive.py" run "${SCRIPT:-$here/script-main.txt}" "$run/steps.tsv"
  kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
  echo "$label launch $i done: $(wc -l < "$run/collector/requests.jsonl") requests"
done
