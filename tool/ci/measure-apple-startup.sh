#!/usr/bin/env bash
# Usage: measure-apple-startup.sh [--launches N] [--udid UDID] [--out FILE]
#
# SIMULATOR numbers only (BLE-632): builds the package for the iOS Simulator
# in Release, links platforms/apple/SizeProbe/startup.swift into an app, and
# launches it N times (default 12), terminating it between launches. The app
# appends `start_ms` (Tugboat.start blocks the main thread this long) and
# `session_start_ms` (first request carrying session_start reaches a loopback
# collector; bounded above by the engine's 3 s flush) to its Documents
# folder; this script collects them into FILE (default build/apple-startup.txt).
#
# A simulator runs on the Mac's CPU: these numbers say nothing about a phone.
# TODO(needs an older iPhone): repeat on a physical low-end iPhone.
#
# Boots the simulator if it is not booted and shuts down only one it booted.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
launches=12
udid=""
out="$root/build/apple-startup.txt"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --launches) launches="$2"; shift 2 ;;
    --udid) udid="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    *) echo "usage: $0 [--launches N] [--udid UDID] [--out FILE]" >&2; exit 2 ;;
  esac
done
[[ -n "$udid" ]] || udid="$(bash "$root/tool/ci/apple-simulator-udid.sh")"
dd="$root/build/ios-sim-dd"
products="$dd/Build/Products/Release-iphonesimulator"
work="$root/build/apple-startup-probe"
mkdir -p "$work/Probe.app"
cd "$root"
xcodebuild build -scheme Tugboat -destination 'generic/platform=iOS Simulator' -configuration Release \
  -derivedDataPath "$dd" CODE_SIGNING_ALLOWED=NO ARCHS=arm64 -quiet >&2
maps="$dd/Build/Intermediates.noindex/GeneratedModuleMaps-iphonesimulator"
modflags=()
for m in TugboatImageCore TugboatImageCoreBridge TugboatSessionEngine; do
  modflags+=(-Xcc "-fmodule-map-file=$maps/$m.modulemap")
done
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
swiftc -O -parse-as-library -target arm64-apple-ios15.0-simulator -sdk "$sdk" -I "$products" "${modflags[@]}" \
  "$root/platforms/apple/SizeProbe/startup.swift" \
  "$products/TugboatCaptureRuntime.o" "$products/TugboatImageCoreBridge.o" "$products/TugboatImageCore.o" \
  "$products/Tugboat.o" "$products/TugboatSessionEngine.o" \
  -lc++ -Xlinker -dead_strip -o "$work/Probe.app/Probe" >&2
cat >"$work/Probe.app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Probe</string>
  <key>CFBundleIdentifier</key><string>com.tugboat.probe</string>
  <key>CFBundleName</key><string>Probe</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>MinimumOSVersion</key><string>15.0</string>
  <key>UILaunchScreen</key><dict/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign - "$work/Probe.app" >&2

booted_by_us=0
if ! xcrun simctl list devices booted | grep -q "$udid"; then
  xcrun simctl boot "$udid"
  booted_by_us=1
fi
xcrun simctl bootstatus "$udid" -b >&2
xcrun simctl uninstall "$udid" com.tugboat.probe 2>/dev/null || true
xcrun simctl install "$udid" "$work/Probe.app"
: >"$out"
for i in $(seq 1 "$launches"); do
  xcrun simctl terminate "$udid" com.tugboat.probe 2>/dev/null || true
  container="$(xcrun simctl get_app_container "$udid" com.tugboat.probe data)"
  rm -f "$container/Documents/probe.txt"
  xcrun simctl launch "$udid" com.tugboat.probe >/dev/null
  sleep 6
  { echo "# launch $i"; cat "$container/Documents/probe.txt"; } >>"$out"
done
xcrun simctl terminate "$udid" com.tugboat.probe 2>/dev/null || true
xcrun simctl uninstall "$udid" com.tugboat.probe || true
if [[ "$booted_by_us" == 1 ]]; then xcrun simctl shutdown "$udid"; fi
echo "wrote $out" >&2
