#!/usr/bin/env bash
# Usage: measure-android-size.sh [--variants "base runtime android ..."] [--out FILE]
#
# Builds the measurement app (platforms/android/size-probe) once per variant in
# release (R8 + resource shrinking on, debug-signed) with one APK per ABI, and
# writes one CSV row per variant and ABI:
#
#   variant,abi,file_bytes,download_bytes
#
# `file_bytes` is the APK on disk; `download_bytes` is `apkanalyzer apk
# download-size` (the estimated compressed download). bundletool is not
# required: the per-ABI APK stands in for the base + ABI split a store sends.
# The diff between two variants is what one piece adds to an app; see
# docs/performance/binary-size-and-cold-start.md for the pairs.
#
# Release builds are heavy: variants build one at a time.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
android="$root/platforms/android"
variants="base runtime android base-okhttp android-okhttp okhttp base-compose android-compose compose full"
out="$root/build/android-size.csv"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --variants) variants="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    *) echo "usage: $0 [--variants \"...\"] [--out FILE]" >&2; exit 2 ;;
  esac
done
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
analyzer="${APKANALYZER:-$(command -v apkanalyzer || true)}"
[[ -n "$analyzer" ]] || analyzer="$ANDROID_HOME/cmdline-tools/latest/bin/apkanalyzer"
[[ -x "$analyzer" ]] || { echo "apkanalyzer not found (set APKANALYZER)" >&2; exit 1; }
if [[ ! -f "$android/local.properties" ]]; then
  printf 'sdk.dir=%s\n' "$ANDROID_HOME" >"$android/local.properties"
fi
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
echo "variant,abi,file_bytes,download_bytes" >"$out"
cd "$android"
for v in $variants; do
  echo ">> building size-probe variant: $v" >&2
  ./gradlew -Ptugboat.sizeProbe="$v" :size-probe:clean :size-probe:assembleRelease --console=plain -q >&2
  dir="$android/size-probe/build/outputs/apk/release"
  for abi in arm64-v8a armeabi-v7a x86_64 universal; do
    apk="$dir/size-probe-$abi-release.apk"
    file_bytes="$(stat -f %z "$apk" 2>/dev/null || stat -c %s "$apk")"
    download_bytes="$("$analyzer" apk download-size "$apk")"
    echo "$v,$abi,$file_bytes,$download_bytes" >>"$out"
  done
  mkdir -p "$(dirname "$out")/apks/$v"
  cp "$dir"/size-probe-*-release.apk "$(dirname "$out")/apks/$v/"
done
echo "wrote $out" >&2
