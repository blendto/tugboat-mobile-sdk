# Usage: measure-android-startup.sh [--serial SERIAL] [--launches N] [--rounds R] [--out FILE]
#
# Cold-start cost on a real Android device (BLE-632). Installs two release
# builds of the size probe (platforms/android/size-probe; build them first with
# `measure-android-size.sh --variants "full-nosdk full"`, which leaves the APKs
# in build/apks/) and launches each N times per round (default 12 x 2 rounds),
# force-stopping between launches. The two apps are identical (same Compose
# Activity, OkHttp client and loopback collector) except for the Tugboat SDK:
#
#   full-nosdk  no SDK: `am start -W` TotalTime is the app's and platform's cost
#   full        every Tugboat piece, live session: `am start -W` TotalTime plus
#               the probe's logcat line (see ProbeVariant.kt)
#
# The variants alternate by round (nosdk, full, nosdk, full, ...) so slow drift
# of the phone (thermal state, background work) lands on both.
# Writes raw rows to FILE (default build/android-startup.csv):
#   variant,launch,total_time_ms,wait_time_ms,start_ms,install_ms,session_start_ms,proc_to_app_ms
# start_ms is Tugboat.start only; install_ms is TugboatCompose.install.
# "Cold" here is a cold process (force-stop); the OS file cache stays warm.
#
# A shared device needs its lock first (one holder at a time):
#   mkdir ~/.cache/tugboat-android-device.lock && echo <task> > ~/.cache/tugboat-android-device.lock/owner
# This script does not take it; it only refuses to run if nobody does.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
serial="${ANDROID_SERIAL:-}"
launches=12
rounds=2
out="$root/build/android-startup.csv"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --serial) serial="$2"; shift 2 ;;
    --launches) launches="$2"; shift 2 ;;
    --rounds) rounds="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    *) echo "usage: $0 [--serial S] [--launches N] [--rounds R] [--out FILE]" >&2; exit 2 ;;
  esac
done
[[ -d "$HOME/.cache/tugboat-android-device.lock" ]] || { echo "take the device lock first" >&2; exit 1; }
adb_() { adb ${serial:+-s "$serial"} "$@"; }
pkg=com.tugboat.probe
echo "variant,launch,total_time_ms,wait_time_ms,start_ms,install_ms,session_start_ms,proc_to_app_ms" >"$out"
activity=.ComposeProbeActivity
for round in $(seq 1 "$rounds"); do
  for v in full-nosdk full; do
    adb_ uninstall "$pkg" >/dev/null 2>&1 || true
    adb_ install -r "$root/build/apks/$v/size-probe-arm64-v8a-release.apk" >/dev/null
    for i in $(seq 1 "$launches"); do
      adb_ shell am force-stop "$pkg"
      adb_ logcat -c
      sleep 1
      res="$(adb_ shell am start -W -n "$pkg/$activity" | tr -d '\r')"
      total="$(awk '/TotalTime:/ {print $2}' <<<"$res")"
      wait_="$(awk '/WaitTime:/ {print $2}' <<<"$res")"
      sleep 5
      log="$(adb_ logcat -d -s TugboatProbe:I | tr -d '\r')"
      start="$(sed -n 's/.*start_ms=\([0-9.]*\).*/\1/p' <<<"$log" | head -1)"
      inst="$(sed -n 's/.*install_ms=\([0-9.]*\).*/\1/p' <<<"$log" | head -1)"
      sess="$(sed -n 's/.*session_start_ms=\([0-9.]*\).*/\1/p' <<<"$log" | head -1)"
      proc="$(sed -n 's/.*proc_to_app_ms=\([0-9.]*\).*/\1/p' <<<"$log" | head -1)"
      echo "$v,$(( (round - 1) * launches + i )),$total,$wait_,$start,$inst,$sess,$proc" >>"$out"
    done
    adb_ shell am force-stop "$pkg"
  done
done
adb_ uninstall "$pkg" >/dev/null 2>&1 || true
echo "wrote $out" >&2
