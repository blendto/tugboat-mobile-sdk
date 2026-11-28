#!/usr/bin/env bash
# Usage: measure-android-startup.sh [--serial SERIAL] [--launches N] [--out FILE]
#
# Cold-start cost on a real Android device (BLE-632). Installs two release
# builds of the size probe (platforms/android/size-probe; build them first with
# `measure-android-size.sh`, which leaves the APKs in build/apks/) and launches
# each N times (default 12), force-stopping between launches:
#
#   base  no SDK: `am start -W` TotalTime is the platform's own cost
#   full  every Tugboat piece, live session: `am start -W` TotalTime plus the
#         probe's logcat line (start_ms, session_start_ms; see ProbeVariant.kt)
#
# Writes raw rows to FILE (default build/android-startup.csv):
#   variant,launch,total_time_ms,wait_time_ms,start_ms,session_start_ms,proc_to_app_ms
# "Cold" here is a cold process (force-stop); the OS file cache stays warm.
#
# The shared device needs the lock first (see the agent rules):
#   mkdir ~/.cache/tugboat-android-device.lock && echo <task> > ~/.cache/tugboat-android-device.lock/owner
# This script does not take it; it only refuses to run if nobody does.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
serial="${ANDROID_SERIAL:-}"
launches=12
out="$root/build/android-startup.csv"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --serial) serial="$2"; shift 2 ;;
    --launches) launches="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    *) echo "usage: $0 [--serial S] [--launches N] [--out FILE]" >&2; exit 2 ;;
  esac
done
[[ -d "$HOME/.cache/tugboat-android-device.lock" ]] || { echo "take the device lock first" >&2; exit 1; }
adb_() { adb ${serial:+-s "$serial"} "$@"; }
pkg=com.tugboat.probe
echo "variant,launch,total_time_ms,wait_time_ms,start_ms,session_start_ms,proc_to_app_ms" >"$out"
for v in base full; do
  activity=.ProbeActivity
  [[ "$v" == full ]] && activity=.ComposeProbeActivity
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
    sess="$(sed -n 's/.*session_start_ms=\([0-9.]*\).*/\1/p' <<<"$log" | head -1)"
    proc="$(sed -n 's/.*proc_to_app_ms=\([0-9.]*\).*/\1/p' <<<"$log" | head -1)"
    echo "$v,$i,$total,$wait_,$start,$sess,$proc" >>"$out"
  done
  adb_ shell am force-stop "$pkg"
done
adb_ uninstall "$pkg" >/dev/null 2>&1 || true
echo "wrote $out" >&2
