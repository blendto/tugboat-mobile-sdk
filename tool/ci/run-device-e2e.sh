#!/usr/bin/env bash
# BLE-788: runs every SDK's end-to-end suite, one after another, on ONE running Android emulator or iOS
# simulator. Each suite is the SDK's own runner (local collector, install, Maestro flow, collector check):
#   flutter  tool/ci/run-flutter-e2e.sh  (sdks/flutter/packages/tugboat/example)
#   rn       tool/ci/run-rn-e2e.sh       (sdks/react-native/example)
#
#   bash tool/ci/run-device-e2e.sh <android|ios> --apps DIR --out DIR [--suites flutter,rn]
#                                  [--device <adb serial | simulator udid>] [--suite-timeout SECONDS]
#
# --apps holds one folder per built app, as the device-e2e workflow downloads them:
#   e2e-app-<suite>-android/app-release.apk
#   e2e-app-flutter-ios/Runner.app.zip, e2e-app-rn-ios/RnExample.app.zip (`ditto` zips, unpacked here)
# Each suite gets its own timeout (default 900 s), its own output folder (<out>/<suite>) and its own result,
# and a failure does not stop the next suite. Each runner uninstalls and reinstalls its app, so every suite
# starts with clean app data. A suite whose app is missing (its build failed) is reported as failed.
# Writes <out>/summary.md (also appended to $GITHUB_STEP_SUMMARY) and <out>/results.tsv.
# Exit: 0 every suite passed, 1 any suite failed or timed out, 2 bad usage.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
usage() { sed -n '2,/^set -/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 2; }

platform="${1:-}"; [ $# -gt 0 ] && shift
apps=""; out=""; suites="flutter,rn"; device=""; suite_timeout=900
while [ $# -gt 0 ]; do
  case "$1" in
    --apps) apps="$2"; shift ;;
    --out) out="$2"; shift ;;
    --suites) suites="$2"; shift ;;
    --device) device="$2"; shift ;;
    --suite-timeout) suite_timeout="$2"; shift ;;
    *) usage ;;
  esac
  shift
done
case "$platform" in android | ios) ;; *) usage ;; esac
[ -n "$apps" ] && [ -n "$out" ] || usage
[[ "$suite_timeout" =~ ^[0-9]+$ ]] || usage
mkdir -p "$out"; out="$(cd "$out" && pwd)"
log() { echo "[device-e2e] $*"; }

# suite -> runner script, Android app file, iOS app zip.
runner_for() { case "$1" in flutter) echo run-flutter-e2e.sh ;; rn) echo run-rn-e2e.sh ;; *) return 1 ;; esac; }
app_for() {
  case "$1:$platform" in
    flutter:android | rn:android) echo app-release.apk ;;
    flutter:ios) echo Runner.app.zip ;;
    rn:ios) echo RnExample.app.zip ;;
  esac
}

# Runs a command with a time limit (macOS has no `timeout`). On expiry the runner gets TERM (it stops its
# collector and the app), then KILL.
run_with_timeout() {
  local limit="$1"; shift
  "$@" &
  local pid=$!
  (
    sleep "$limit"
    kill -0 "$pid" 2>/dev/null || exit 0
    echo "[device-e2e] time limit of ${limit}s reached; stopping the suite" >&3
    : > "$out/.timed-out"
    kill -TERM "$pid" 2>/dev/null; sleep 15; kill -KILL "$pid" 2>/dev/null
    # Whatever the runner could not stop: Maestro (installed in ~/.maestro-cli) and the collector, which
    # would otherwise hold port 3000 for the next suite.
    pkill -f '\.maestro-cli/' 2>/dev/null
    pkill -f 'capture-collector/capture_collector\.py' 2>/dev/null
  ) 3>&2 2>/dev/null &   # 2>/dev/null: no "Terminated" line when its sleep is stopped below
  local watchdog=$!
  wait "$pid"; local rc=$?
  # Stop the watchdog and its `sleep`: an orphaned sleep keeps the step's output open until the limit.
  pkill -P "$watchdog" 2>/dev/null; kill "$watchdog" 2>/dev/null; wait "$watchdog" 2>/dev/null
  return "$rc"
}

printf 'suite\tresult\tseconds\n' > "$out/results.tsv"
failed=0
IFS=, read -ra wanted <<< "${suites// /}"
for suite in "${wanted[@]}"; do
  [ -n "$suite" ] || continue
  runner="$(runner_for "$suite")" || { echo "error: unknown suite '$suite' (flutter, rn)" >&2; exit 2; }
  echo "::group::$suite on $platform"
  start=$(date +%s)
  result=""
  app="$apps/e2e-app-$suite-$platform/$(app_for "$suite")"
  if [ ! -f "$app" ]; then
    log "$suite: no app at $app (did its build fail?)"
    result="no app"
  else
    if [ "$platform" = ios ]; then
      unpacked="$apps/e2e-app-$suite-$platform/unpacked"
      rm -rf "$unpacked"; mkdir -p "$unpacked"
      ditto -x -k "$app" "$unpacked"
      app="$(find "$unpacked" -maxdepth 1 -name '*.app' -print -quit)"
    fi
    rm -f "$out/.timed-out"
    args=("$platform" --app "$app" --out "$out/$suite")
    [ -n "$device" ] && args+=(--device "$device")
    run_with_timeout "$suite_timeout" bash "$here/$runner" "${args[@]}"
    rc=$?
    if [ -f "$out/.timed-out" ]; then result="timed out"
    elif [ "$rc" -eq 0 ]; then result="passed"
    elif [ "$rc" -eq 1 ]; then result="failed"
    else result="could not run (exit $rc)"
    fi
  fi
  secs=$(( $(date +%s) - start ))
  echo "::endgroup::"
  log "$suite: $result in ${secs}s"
  [ "$result" = passed ] || failed=1
  printf '%s\t%s\t%s\n' "$suite" "$result" "$secs" >> "$out/results.tsv"
done
rm -f "$out/.timed-out"

{
  echo "### End-to-end suites on $platform"
  echo
  echo "| Suite | Result | Time |"
  echo "|---|---|---|"
  tail -n +2 "$out/results.tsv" | while IFS=$'\t' read -r s r t; do
    mark="✅"; [ "$r" = passed ] || mark="❌"
    echo "| $s | $mark $r | ${t}s |"
  done
} > "$out/summary.md"
cat "$out/summary.md"
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$out/summary.md" >> "$GITHUB_STEP_SUMMARY"
exit "$failed"
