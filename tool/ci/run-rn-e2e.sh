#!/usr/bin/env bash
# BLE-697: end-to-end run of the React Native sample app on a RUNNING Android emulator or iOS simulator.
# Starts the local capture collector, installs the app, runs the Maestro flow
# (sdks/react-native/example/e2e/shop-flow.yaml), then checks what the collector received with
# tool/ci/verify-collector-run.py. Exit: 0 both pass, 1 the flow or the verifier failed, 2 could not run.
#
#   bash tool/ci/run-rn-e2e.sh <android|ios> --app <app-release.apk | RnExample.app> [--out DIR]
#                              [--device <adb serial | simulator udid>] [--flow FILE] [--port N]
#
# Needs: `maestro` on PATH (or $MAESTRO), python3, and a booted device. Android: adb. iOS: xcrun.
# The collector listens on 127.0.0.1:<port> (default 3000). Android reaches it through
# `adb reverse tcp:3000 tcp:<port>` (the app's URL is http://localhost:3000); the iOS simulator shares
# the Mac's network (http://127.0.0.1:3000), so the port must be 3000 there.
# Writes to --out (default ./rn-e2e-out): collector/ (requests.jsonl, frames/), collector.log,
# maestro-report.xml, maestro/ (Maestro's own output and screenshots), verify.txt.
# Another app can reuse this script (tool/ci/run-flutter-e2e.sh does): E2E_PACKAGE is its application id and
# E2E_VERIFY_ARGS replaces the verify-collector-run.py options below; --flow picks its flow.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
pkg="${E2E_PACKAGE:-com.tugboat.rnexample}"
# Default checks for the React Native flow: every control shop-flow.yaml taps on both platforms, by testID,
# and the card number it types into the Payment screen's sensitive field must not be in anything sent.
verify_args="${E2E_VERIFY_ARGS:---min-taps 8 --min-scrolls 1 --min-routes 4 \
--expect-route Catalog --expect-route Cart --expect-route Shipping --expect-route Payment \
--expect-tap home-catalog --expect-tap catalog-tab-popular --expect-tap catalog-chip-bags \
--expect-tap catalog-toggle-view --expect-tap product-add-mini-crossbody --expect-tap catalog-view-cart \
--expect-tap cart-plus-mini-crossbody --expect-tap cart-continue-shipping --expect-tap shipping-name \
--expect-tap shipping-email --expect-tap shipping-continue --expect-tap payment-card-number \
--forbid-text 4242424242424242 --min-frames 5}"

usage() { sed -n '2,/^set -/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 2; }

platform="${1:-}"; [ $# -gt 0 ] && shift
app=""; out="rn-e2e-out"; device=""; flow="$root/sdks/react-native/example/e2e/shop-flow.yaml"; port=3000
while [ $# -gt 0 ]; do
  case "$1" in
    --app) app="$2"; shift ;;
    --out) out="$2"; shift ;;
    --device) device="$2"; shift ;;
    --flow) flow="$2"; shift ;;
    --port) port="$2"; shift ;;
    *) usage ;;
  esac
  shift
done
case "$platform" in android | ios) ;; *) usage ;; esac
[ -n "$app" ] || usage
[ -e "$app" ] || { echo "error: app not found: $app" >&2; exit 2; }
[ -f "$flow" ] || { echo "error: flow not found: $flow" >&2; exit 2; }
if [ "$platform" = ios ] && [ "$port" != 3000 ]; then
  echo "error: the iOS build talks to 127.0.0.1:3000, so --port must be 3000" >&2; exit 2
fi
maestro="${MAESTRO:-maestro}"
command -v "$maestro" >/dev/null || { echo "error: maestro not found (set MAESTRO or put it on PATH)" >&2; exit 2; }

mkdir -p "$out"; out="$(cd "$out" && pwd)"
rm -rf "$out/collector" "$out/maestro" "$out/maestro-report.xml" "$out/verify.txt"
log() { echo "[rn-e2e] $*"; }

if [ "$platform" = android ]; then
  command -v adb >/dev/null || { echo "error: adb not found" >&2; exit 2; }
  if [ -z "$device" ]; then
    device="$(adb devices | awk 'NR>1 && $2=="device"{print $1; exit}')"
  fi
  [ -n "$device" ] || { echo "error: no Android device on adb" >&2; exit 2; }
else
  command -v xcrun >/dev/null || { echo "error: xcrun not found" >&2; exit 2; }
  device="${device:-booted}"
fi
log "$platform device $device, app $app, output $out"

collector_pid=""
cleanup() {
  set +e
  [ -n "$collector_pid" ] && kill "$collector_pid" 2>/dev/null
  if [ "$platform" = android ]; then
    adb -s "$device" reverse --remove tcp:3000 >/dev/null 2>&1
    adb -s "$device" shell am force-stop "$pkg" >/dev/null 2>&1
  else
    xcrun simctl terminate "$device" "$pkg" >/dev/null 2>&1
  fi
}
trap cleanup EXIT
trap 'exit 2' INT TERM

python3 -I "$root/tool/dev/capture-collector/capture_collector.py" --host 127.0.0.1 --port "$port" --out "$out/collector" \
  > "$out/collector.log" 2>&1 &
collector_pid=$!
up=0
for _ in $(seq 1 20); do
  if python3 -I -c "import sys,urllib.request as u; u.urlopen('http://127.0.0.1:%s/health' % sys.argv[1], timeout=2)" "$port" 2>/dev/null; then up=1; break; fi
  kill -0 "$collector_pid" 2>/dev/null || break
  sleep 0.5
done
[ "$up" = 1 ] || { echo "error: the collector did not start on 127.0.0.1:$port:" >&2; cat "$out/collector.log" >&2; exit 2; }

if [ "$platform" = android ]; then
  # A cold-booted CI emulator (its AVD snapshot failed to load) can raise "Quickstep isn't
  # responding" over the app while the launcher catches up, and every Maestro assertion then
  # fails behind that dialog (PR #300, run 48015667157). Wait for the boot to finish, hide
  # system error dialogs (ANRs are still logged; an ANR in the app under test still fails
  # the collector check), and close any dialog already showing.
  adb -s "$device" wait-for-device
  for _ in $(seq 1 60); do
    [ "$(adb -s "$device" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break
    sleep 2
  done
  adb -s "$device" shell settings put global hide_error_dialogs 1 >/dev/null 2>&1 || true
  adb -s "$device" shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1 || true
  adb -s "$device" shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
  adb -s "$device" reverse tcp:3000 "tcp:$port" >/dev/null || { echo "error: adb reverse failed" >&2; exit 2; }
  adb -s "$device" uninstall "$pkg" >/dev/null 2>&1
  adb -s "$device" install -r "$app" > "$out/install.log" 2>&1 || { echo "error: adb install failed:" >&2; cat "$out/install.log" >&2; exit 2; }
else
  xcrun simctl uninstall "$device" "$pkg" >/dev/null 2>&1
  xcrun simctl install "$device" "$app" > "$out/install.log" 2>&1 || { echo "error: simctl install failed:" >&2; cat "$out/install.log" >&2; exit 2; }
fi

log "maestro: $("$maestro" --version 2>/dev/null | tail -1)"
mkdir -p "$out/maestro"
"$maestro" --device "$device" test "$flow" \
  --format junit --output "$out/maestro-report.xml" \
  --test-output-dir "$out/maestro" --debug-output "$out/maestro/debug" 2>&1 | tee "$out/maestro.log"
flow_rc=${PIPESTATUS[0]}

if [ "$platform" = android ]; then adb -s "$device" logcat -d -t 3000 > "$out/logcat.txt" 2>&1; fi

# Let the last batch arrive, then stop the app so nothing is still in flight.
sleep 3
if [ "$platform" = android ]; then adb -s "$device" shell am force-stop "$pkg" >/dev/null 2>&1
else xcrun simctl terminate "$device" "$pkg" >/dev/null 2>&1; fi
sleep 1

log "verifying what the collector received"
# shellcheck disable=SC2086 # the options are a word list on purpose
python3 -I "$here/verify-collector-run.py" "$out/collector" --platform "$platform" $verify_args 2>&1 | tee "$out/verify.txt"
verify_rc=${PIPESTATUS[0]}

if [ "$flow_rc" -ne 0 ]; then log "FAILED: the Maestro flow exited $flow_rc"; fi
if [ "$verify_rc" -ne 0 ]; then log "FAILED: the collector check exited $verify_rc"; fi
[ "$flow_rc" -eq 0 ] && [ "$verify_rc" -eq 0 ] && { log "passed"; exit 0; }
exit 1
