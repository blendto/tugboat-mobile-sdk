#!/usr/bin/env bash
# BLE-730: React Native tap identity regression gate. Run it before every React Native release and
# every React Native version bump (docs/releases/process.md).
#
# usage: tools/gate.sh [--android] [--ios] [--launches N] [--out DIR] [--no-prepare] [--keep-build]
#   no platform flag = both. Builds Release twice per platform (with and without testIDs; the stripped
#   bundle is verified), runs tools/script-main.txt for N cold launches (default 3) of each build against
#   a fresh capture collector, and prints the verdict of tools/gate.py. Exit: 0 pass, 1 fail, 2 could not run.
#   Needs: Android = a device on adb ($ANDROID_SERIAL, default the Nokia 5.4); iOS = Xcode with a simulator
#   ($SIM_NAME, default "iPhone 17"; it boots its own and shuts it down; one that is already booted is left alone).
#   SCRIPT=tools/script-scroll.txt runs the BLE-685 scroll step set instead of the tap script (one swipe
#   per scroller kind; gate.py then checks one scroll event per swipe, and the same fingerprints across
#   launches). SCRIPT is relative to the directory you run gate.sh from (run it from example/).
#   --no-prepare skips the in-repo Android SDK publish to .local-maven and `pod install`.
#   Takes the shared device lock (~/.cache/tugboat-android-device.lock) while it uses the device.
#   Cleans up: collectors, the adb reverse (restored when tcp:3000 was reversed before), the app it installed,
#   the simulator it booted, the device lock it took, and $out/build (APKs, DerivedData; kept on exit 2 for its logs, or with --keep-build).
#   Leaves behind: an example app that was already on the phone is replaced by the gate's `noid` build; both
#   gitignored `local.properties` (platforms/android, example/android) are written when missing.
#   It never uses a simulator it did not boot itself: if `simctl boot` fails it exits 2.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
example="$(cd "$here/.." && pwd)"
root="$(cd "$example/../../.." && pwd)"
do_android=0; do_ios=0; launches=3; out=""; prepare=1; keep_build=0
while [ $# -gt 0 ]; do
  case "$1" in
    --android) do_android=1 ;; --ios) do_ios=1 ;; --no-prepare) prepare=0 ;; --keep-build) keep_build=1 ;;
    --launches) launches="$2"; shift ;; --out) out="$2"; shift ;;
    *) echo "usage: gate.sh [--android] [--ios] [--launches N] [--out DIR] [--no-prepare] [--keep-build]" >&2; exit 2 ;;
  esac
  shift
done
if [ $do_android = 0 ] && [ $do_ios = 0 ]; then do_android=1; do_ios=1; fi
out="${out:-${TMPDIR:-/tmp}/tugboat-rn-tap-gate-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$out"; out="$(cd "$out" && pwd)"
serial="${ANDROID_SERIAL:-PD21ADD664007704}"; export ANDROID_SERIAL="$serial"
lock="$HOME/.cache/tugboat-android-device.lock"; owner="rn-tap-gate-$$"
have_lock=0; reversed=0; installed_pkg=0; sim_udid=""; sim_booted=0; prior_reverse=""
pkg=com.tugboat.rnexample
log() { echo "[gate] $*"; }

release_lock() {  # only the lock this run took (a lock whose owner file names another run is not ours)
  if [ "$have_lock" = 1 ] && [ "$(cat "$lock/owner" 2>/dev/null)" = "$owner" ]; then rm -rf "$lock"; fi
  have_lock=0
}

restore_reverse() {
  adb -s "$serial" reverse --remove tcp:3000 >/dev/null 2>&1
  [ -n "$prior_reverse" ] && adb -s "$serial" reverse tcp:3000 "$prior_reverse" >/dev/null 2>&1
  reversed=0
}

cleanup() {
  rc=$?
  set +e
  [ "$reversed" = 1 ] && restore_reverse
  [ "$installed_pkg" = 1 ] && adb -s "$serial" uninstall "$pkg" >/dev/null 2>&1
  [ "$sim_booted" = 1 ] && xcrun simctl shutdown "$sim_udid" >/dev/null 2>&1
  release_lock
  jobs -p | xargs kill 2>/dev/null
  # a run that could not start (exit 2) keeps its build logs for the message that names them
  if [ "$keep_build" = 0 ] && [ "$rc" -le 1 ]; then rm -rf "$out/build"; fi
}
trap cleanup EXIT
trap 'exit 2' INT TERM

wait_for_load() {  # the 1-minute load average must be 20 or less
  for _ in $(seq 1 30); do
    l=$(uptime | sed 's/.*load averages*: *//' | awk '{print int($1)}')
    [ "$l" -le 20 ] && return 0
    log "load $l > 20, waiting a minute"; sleep 60
  done
  echo "machine stayed busy" >&2; exit 2
}

port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
log "collector port $port; output $out"
wait_for_load

variant_env() { if [ "$1" = noid ]; then echo STRIP_TESTID=1; else echo STRIP_TESTID=0; fi; }
ensure_node_modules() {
  [ -d "$example/node_modules" ] || (cd "$example" && npm install --no-audit --no-fund) > "$out/npm-install.log" 2>&1 || exit 2
}

# ---- builds (no device needed) --------------------------------------------------------------------
if [ $do_android = 1 ]; then
  { command -v adb >/dev/null && adb -s "$serial" get-state >/dev/null 2>&1; } || { echo "no Android device $serial on adb" >&2; exit 2; }
  sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
  [ -f "$root/platforms/android/local.properties" ] || echo "sdk.dir=$sdk" > "$root/platforms/android/local.properties"
  [ -f "$example/android/local.properties" ] || echo "sdk.dir=$sdk" > "$example/android/local.properties"
  if [ $prepare = 1 ]; then
    log "android: publishing the in-repo SDKs to .local-maven"
    (cd "$root/platforms/android" && ./gradlew --no-daemon :capture-runtime:publishAllPublicationsToLocalCaptureRepository \
      :tugboat-android:publishAllPublicationsToLocalCaptureRepository :tugboat-okhttp:publishAllPublicationsToLocalCaptureRepository) \
      > "$out/android-publish.log" 2>&1 || { echo "SDK publish failed, see $out/android-publish.log" >&2; exit 2; }
  fi
  ensure_node_modules
  mkdir -p "$out/build"
  for v in withid noid; do
    log "android: building Release ($v)"
    ( export $(variant_env $v); cd "$example/android" && ./gradlew --no-daemon -PreactNativeArchitectures=arm64-v8a \
        :app:createBundleReleaseJsAndAssets --rerun :app:assembleRelease ) > "$out/build/android-$v.log" 2>&1 \
      || { echo "android $v build failed, see $out/build/android-$v.log" >&2; exit 2; }
    cp "$example/android/app/build/outputs/apk/release/app-release.apk" "$out/build/android-$v.apk"
    unzip -p "$out/build/android-$v.apk" assets/index.android.bundle > "$out/build/android-$v.bundle" || exit 2
    python3 "$here/verify-strip.py" $v "$out/build/android-$v.bundle" "$example" || exit 2
  done
fi

if [ $do_ios = 1 ]; then
  command -v xcodebuild >/dev/null || { echo "no Xcode" >&2; exit 2; }
  ensure_node_modules
  mkdir -p "$out/build"
  if [ $prepare = 1 ] || [ ! -d "$example/ios/Pods" ]; then
    log "ios: pod install"
    (cd "$example/ios" && pod install) > "$out/pod-install.log" 2>&1 || { echo "pod install failed, see $out/pod-install.log" >&2; exit 2; }
  fi
  sim_udid="$(python3 - "${SIM_NAME:-iPhone 17}" <<'PY'
import json, subprocess, sys
d = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
for rt, devs in sorted(d.items(), reverse=True):
    for x in devs:
        if x["name"] == sys.argv[1] and x["state"] == "Shutdown":
            print(x["udid"]); sys.exit()
sys.exit("no shut-down simulator named " + sys.argv[1])
PY
)" || { echo "no free simulator" >&2; exit 2; }
  for v in withid noid; do
    log "ios: building Release ($v)"
    ( export $(variant_env $v) TUGBOAT_COLLECTOR_PORT="$port"
      xcodebuild build-for-testing -workspace "$example/ios/RnExample.xcworkspace" -scheme RnExample -configuration Release \
        -destination "platform=iOS Simulator,id=$sim_udid" -derivedDataPath "$out/build/ios-dd-$v" ) > "$out/build/ios-$v.log" 2>&1 \
      || { echo "ios $v build failed, see $out/build/ios-$v.log" >&2; exit 2; }
    b="$(find "$out/build/ios-dd-$v" -name main.jsbundle -path '*Release-iphonesimulator*' | head -1)"
    python3 "$here/verify-strip.py" $v "$b" "$example" || exit 2
    grep -aqE "(127\.0\.0\.1|localhost):$port" "$b" || { echo "ios $v bundle does not have collector port $port (collector-port.js did not rewrite it)" >&2; exit 2; }
  done
fi

# ---- runs -----------------------------------------------------------------------------------------
if [ $do_android = 1 ]; then
  log "android: taking the device lock"
  mkdir -p "$(dirname "$lock")"
  for _ in $(seq 1 40); do
    if mkdir "$lock" 2>/dev/null; then
      echo "$owner" > "$lock/owner"
      [ "$(cat "$lock/owner")" = "$owner" ] && have_lock=1
      break
    fi
    sleep 60
  done
  [ $have_lock = 1 ] || { echo "device lock held by $(cat "$lock/owner" 2>/dev/null), gave up" >&2; exit 2; }
  if adb -s "$serial" shell pm list packages "$pkg" | grep -q "$pkg"; then
    log "android: $pkg was already installed; it is replaced and kept"
  else
    installed_pkg=1
  fi
  prior_reverse="$(adb -s "$serial" reverse --list 2>/dev/null | awk '$2=="tcp:3000"{print $3}')"
  [ -z "$prior_reverse" ] || log "android: tcp:3000 was reversed to $prior_reverse; it is restored afterwards"
  adb -s "$serial" reverse tcp:3000 "tcp:$port" >/dev/null && reversed=1
  for v in withid noid; do
    adb -s "$serial" install -r "$out/build/android-$v.apk" > "$out/build/android-install-$v.log" 2>&1 \
      || { echo "adb install failed, see $out/build/android-install-$v.log" >&2; exit 2; }
    PORT="$port" bash "$here/run-matrix.sh" "android-$v" "$launches" "$out" || { echo "run-matrix.sh android-$v failed" >&2; exit 2; }
  done
  restore_reverse
  if [ $installed_pkg = 1 ]; then adb -s "$serial" uninstall "$pkg" >/dev/null 2>&1; installed_pkg=0; fi
  release_lock
fi

if [ $do_ios = 1 ]; then
  log "ios: booting simulator $sim_udid"
  # A simulator that is not Shutdown now was booted by someone else since we picked it: not ours to use.
  xcrun simctl boot "$sim_udid" || { echo "simctl boot $sim_udid failed (booted by someone else meanwhile?); not using it" >&2; exit 2; }
  sim_booted=1
  xcrun simctl bootstatus "$sim_udid" -b > /dev/null 2>&1
  for v in withid noid; do
    PORT="$port" BUILD_DIR="$out/build/ios-dd-$v" bash "$here/run-matrix-ios.sh" "ios-$v" "$launches" "$out" "$sim_udid" \
      || { echo "run-matrix-ios.sh ios-$v failed" >&2; exit 2; }
  done
fi

# ---- verdict --------------------------------------------------------------------------------------
oses=""; [ $do_android = 1 ] && oses="android"; [ $do_ios = 1 ] && oses="${oses:+$oses,}ios"
python3 "$here/gate.py" "$out" --oses "$oses" --variants withid,noid --launches "$launches" --script "${SCRIPT:-$here/script-main.txt}" | tee "$out/summary.txt"
exit "${PIPESTATUS[0]}"
