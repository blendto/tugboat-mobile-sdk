#!/usr/bin/env bash
# Copies the Apple capture runtime into the Flutter plugin's Swift package, so the
# plugin builds it itself with Swift Package Manager or CocoaPods and needs no
# CocoaPods trunk pod (trunk is read-only from December 2, 2026):
#
#   sdks/flutter/packages/tugboat/ios/tugboat/Sources/
#     TugboatCaptureRuntime/   <- platforms/apple/Sources/TugboatCaptureRuntime (Swift)
#     TugboatImageCoreBridge/  <- platforms/apple/Sources/TugboatImageCoreBridge (Objective-C++),
#                                 its header under include/, and core/image-processing under image-core/
#
# The copies are committed (pub.dev packs what is in git), so edit the originals and
# run this script; never edit the copies. The copies are verbatim.
#
#   bash tool/ci/vendor-flutter-ios.sh           # refresh the copies
#   bash tool/ci/vendor-flutter-ios.sh --check   # fail when the copies are stale (CI)
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
dest_root="$root/sdks/flutter/packages/tugboat/ios/tugboat/Sources"

mode="${1:-write}"
case "$mode" in write | --check) ;; *) echo "usage: $0 [--check]" >&2; exit 2 ;; esac

vendor() { # <destination Sources dir>
  local dest="$1"
  local runtime="$dest/TugboatCaptureRuntime" bridge="$dest/TugboatImageCoreBridge"
  rm -rf "$runtime" "$bridge"
  mkdir -p "$runtime" "$bridge/include" "$bridge/image-core"

  (cd "$root/platforms/apple/Sources/TugboatCaptureRuntime" && find . -name '*.swift' -print0 |
    while IFS= read -r -d '' file; do
      mkdir -p "$runtime/$(dirname "$file")"
      cp "$file" "$runtime/$file"
    done)

  cp "$root/platforms/apple/Sources/TugboatImageCoreBridge/TugboatImageCoreBridge.h" "$bridge/include/"
  cp "$root/platforms/apple/Sources/TugboatImageCoreBridge/TugboatImageCoreBridge.mm" "$bridge/"
  cp -R "$root/core/image-processing/src" "$root/core/image-processing/include" "$bridge/image-core/"
  find "$dest" -name '.DS_Store' -delete
}

if [[ "$mode" == "--check" ]]; then
  scratch="$(mktemp -d)"
  trap 'rm -rf "$scratch"' EXIT
  vendor "$scratch"
  stale=0
  for dir in TugboatCaptureRuntime TugboatImageCoreBridge; do
    if ! diff -r "$scratch/$dir" "$dest_root/$dir" >"$scratch/diff.txt" 2>&1; then
      stale=1
      head -n 40 "$scratch/diff.txt" >&2
    fi
  done
  if [[ "$stale" -ne 0 ]]; then
    echo "::error::The Flutter plugin's vendored capture runtime is stale. Run: bash tool/ci/vendor-flutter-ios.sh" >&2
    exit 1
  fi
  echo "The Flutter plugin's vendored capture runtime matches platforms/apple and core/image-processing."
  exit 0
fi

vendor "$dest_root"
echo "vendor-flutter-ios: $(find "$dest_root/TugboatCaptureRuntime" "$dest_root/TugboatImageCoreBridge" -type f | wc -l | tr -d ' ') files in ${dest_root#"$root/"}"
