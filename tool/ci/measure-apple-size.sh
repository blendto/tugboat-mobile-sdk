#!/usr/bin/env bash
# Usage: measure-apple-size.sh [--out FILE]
#
# Builds the package's targets for iOS arm64 in Release (xcodebuild, no
# signing), then links three tiny apps from platforms/apple/SizeProbe with
# swiftc (-O, dead-strip, symbols stripped as an App Store build strips them):
#
#   base     nothing added
#   runtime  + TugboatCaptureRuntime (pixel runtime and the C++ image core)
#   tugboat  + Tugboat (Swift host, SwiftUI adapter, session engine, runtime)
#
# Writes `variant,binary_bytes,text_bytes,data_bytes` (Mach-O file size and
# the __TEXT / __DATA sizes `size -m` reports) and keeps the linkmaps. An
# app's download is this binary plus its other files, compressed; the diff
# between variants is what the SDK adds. Needs Xcode; no simulator is used,
# so the numbers do not depend on one.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="$root/build/apple-size.csv"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) out="$2"; shift 2 ;;
    *) echo "usage: $0 [--out FILE]" >&2; exit 2 ;;
  esac
done
dd="$root/build/ios-dd"
products="$dd/Build/Products/Release-iphoneos"
work="$(dirname "$out")/apple-probe"
mkdir -p "$work"
cd "$root"
xcodebuild build -scheme Tugboat -destination 'generic/platform=iOS' -configuration Release \
  -derivedDataPath "$dd" CODE_SIGNING_ALLOWED=NO -quiet >&2
maps="$dd/Build/Intermediates.noindex/GeneratedModuleMaps-iphoneos"
modflags=()
for m in TugboatImageCore TugboatImageCoreBridge TugboatSessionEngine; do
  modflags+=(-Xcc "-fmodule-map-file=$maps/$m.modulemap")
done
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
runtime_objs=("$products/TugboatCaptureRuntime.o" "$products/TugboatImageCoreBridge.o" "$products/TugboatImageCore.o")
tugboat_objs=("${runtime_objs[@]}" "$products/Tugboat.o" "$products/TugboatSessionEngine.o")
echo "variant,binary_bytes,text_bytes,data_bytes" >"$out"
for v in base runtime tugboat; do
  case "$v" in
    base) objs=() ;;
    runtime) objs=("${runtime_objs[@]}") ;;
    tugboat) objs=("${tugboat_objs[@]}") ;;
  esac
  bin="$work/probe-$v"
  swiftc -O -parse-as-library -target arm64-apple-ios15.0 -sdk "$sdk" -I "$products" "${modflags[@]}" \
    "$root/platforms/apple/SizeProbe/$v.swift" ${objs[@]+"${objs[@]}"} \
    -lc++ -Xlinker -dead_strip -Xlinker -map -Xlinker "$work/probe-$v.linkmap" -o "$bin" >&2
  strip -x "$bin"
  bytes="$(stat -f %z "$bin")"
  text="$(size -m "$bin" | awk '/Segment __TEXT:/ {print $3}')"
  data="$(size -m "$bin" | awk '/Segment __DATA:/ {print $3}')"
  echo "$v,$bytes,${text:-0},${data:-0}" >>"$out"
done
echo "wrote $out" >&2
