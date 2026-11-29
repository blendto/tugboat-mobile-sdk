#!/usr/bin/env bash
# Copies the native iOS sources into sdks/react-native/ios/vendor/ so the npm
# package compiles them itself (TugboatReactNative.podspec): the Swift host, the
# capture runtime and its image bridge, the session engine, the image core and the
# privacy manifest. Runs as `prepack` and by hand for local development; the output
# is generated and ignored by version control. The source sets are the ones
# Tugboat.podspec, TugboatCaptureRuntime.podspec and TugboatSessionEngine.podspec list.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
root="$(cd "$here/../.." && pwd)"
dest="$here/ios/vendor"

for dir in platforms/apple/Sources/Tugboat platforms/apple/Sources/TugboatCaptureRuntime \
  platforms/apple/Sources/TugboatImageCoreBridge core/session-engine core/image-processing; do
  if [[ ! -d "$root/$dir" ]]; then
    echo "vendor-ios: $dir not found. Run this from a checkout of the repository." >&2
    exit 1
  fi
done

rm -rf "$dest"
mkdir -p "$dest"/{host,capture-runtime,image-core-bridge,privacy} \
  "$dest/session-engine/third_party/double-conversion" "$dest/image-core"

copy_swift() { # <source dir> <destination dir>: every .swift file, keeping the layout
  (cd "$1" && find . -name '*.swift' -print0 |
    while IFS= read -r -d '' file; do
      mkdir -p "$2/$(dirname "$file")"
      cp "$file" "$2/$file"
    done)
}

# Swift host (the pod's source set); the privacy manifest goes to privacy/.
copy_swift "$root/platforms/apple/Sources/Tugboat" "$dest/host"
cp "$root/platforms/apple/Sources/Tugboat/PrivacyInfo.xcprivacy" "$dest/privacy/"

# Capture runtime (Swift) and its Objective-C++ bridge to the image core.
copy_swift "$root/platforms/apple/Sources/TugboatCaptureRuntime" "$dest/capture-runtime"
cp "$root"/platforms/apple/Sources/TugboatImageCoreBridge/*.{h,mm} "$dest/image-core-bridge/"

# In the vendored single module the bridge is part of the module, so the copy drops the
# `import TugboatImageCoreBridge` line (the original stays untouched: editing the
# published runtime's sources would need a runtime version bump).
sed -i.bak '/^import TugboatImageCoreBridge$/d' "$dest/capture-runtime/CaptureRuntime.swift"
rm -f "$dest/capture-runtime/CaptureRuntime.swift.bak"
if grep -rq 'import TugboatImageCoreBridge' "$dest/capture-runtime"; then
  echo "vendor-ios: 'import TugboatImageCoreBridge' is still present under capture-runtime/ after the sed; the import line changed, update the sed." >&2
  exit 1
fi

# Session engine (C++17, C ABI) and the double-conversion it vendors.
cp -R "$root/core/session-engine/src" "$root/core/session-engine/include" "$dest/session-engine/"
cp -R "$root/core/session-engine/third_party/double-conversion/double-conversion" \
  "$dest/session-engine/third_party/double-conversion/"
cp "$root/core/session-engine/third_party/double-conversion/LICENSE" \
  "$dest/session-engine/third_party/double-conversion/"

# Image core (C++17, C ABI).
cp -R "$root/core/image-processing/src" "$root/core/image-processing/include" "$dest/image-core/"

find "$dest" -name '.DS_Store' -delete

echo "vendor-ios: $(find "$dest" -type f | wc -l | tr -d ' ') files in ${dest#"$root/"}"
