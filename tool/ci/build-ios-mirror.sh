#!/usr/bin/env bash
# Assembles the Swift Package Manager mirror of the native iOS SDK, the tree that
# publish-apple-swiftpm.yml pushes to github.com/blendto/tugboat-ios-sdk and tags
# with plain semver (SwiftPM reads versions only from tags like `0.1.4`, and this
# repository's tags are `apple-host-v0.1.4`, `v0.13.0` (pub.dev) and so on).
#
#   bash tool/ci/build-ios-mirror.sh <out-dir>
#
# The mirror keeps this repository's layout, so the root Package.swift works there
# unchanged apart from its test targets, which need fixtures the mirror does not
# carry and are dropped. It holds:
#   Package.swift                       root Package.swift without .testTarget(...)
#   core/image-processing, core/session-engine
#   platforms/apple/Sources/{Tugboat,TugboatCaptureRuntime,TugboatImageCoreBridge}
#   LICENSE, CHANGELOG.md (the Swift host's), README.md (generated)
# <out-dir> is emptied first, except .git, so the result can be committed as is.
set -euo pipefail

out="${1:-}"
[[ -n "$out" ]] || { echo "usage: $0 <out-dir>" >&2; exit 2; }
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
[[ "$out" != "$root" ]] || { echo "error: <out-dir> must not be the repository root" >&2; exit 2; }

version="$(sed -nE 's/^[[:space:]]*static let current = "([^"]+)".*/\1/p' \
  "$root/platforms/apple/Sources/Tugboat/TugboatVersion.swift" | head -1)"
[[ -n "$version" ]] || { echo "error: could not read TugboatVersion.current" >&2; exit 1; }

find "$out" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +

mkdir -p "$out/core" "$out/platforms/apple/Sources"
cp -R "$root/core/image-processing" "$root/core/session-engine" "$out/core/"
for target in Tugboat TugboatCaptureRuntime TugboatImageCoreBridge; do
  cp -R "$root/platforms/apple/Sources/$target" "$out/platforms/apple/Sources/"
done
cp "$root/LICENSE" "$out/LICENSE"
cp "$root/platforms/apple/Sources/Tugboat/CHANGELOG.md" "$out/CHANGELOG.md"

python3 -I - "$root/Package.swift" "$out/Package.swift" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
out, i, dropped = [], 0, 0
while True:
    j = src.find(".testTarget(", i)
    if j < 0:
        out.append(src[i:])
        break
    # Drop the comment lines directly above the test target, then the call itself.
    line_start = src.rfind("\n", 0, j) + 1
    k = line_start
    while True:
        prev = src.rfind("\n", 0, k - 1) + 1 if k > 0 else 0
        if k > 0 and src[prev:k].strip().startswith("//"):
            k = prev
        else:
            break
    out.append(src[i:k])
    depth, p = 0, j + len(".testTarget")
    while True:
        c = src[p]
        depth += c == "("
        depth -= c == ")"
        p += 1
        if depth == 0:
            break
    if src[p] == ",":
        p += 1
    if src[p] == "\n":
        p += 1
    i, dropped = p, dropped + 1
text = "".join(out)
if dropped == 0 or ".testTarget" in text:
    sys.exit("error: could not drop the test targets from Package.swift")
header = ("// Generated from github.com/blendto/tugboat-mobile-sdk (Package.swift) by\n"
          "// tool/ci/build-ios-mirror.sh. Edit it there, not here.\n")
lines = text.split("\n", 1)
open(sys.argv[2], "w").write(lines[0] + "\n" + header + lines[1])
PY

# Every path the manifest names must exist in the mirror.
missing=0
while IFS= read -r path; do
  [[ -e "$out/$path" ]] || { echo "error: Package.swift names $path, which the mirror lacks" >&2; missing=1; }
done < <(sed -nE 's/^[[:space:]]*path: "([^"]+)".*/\1/p' "$out/Package.swift")
[[ "$missing" -eq 0 ]] || exit 1

cat >"$out/README.md" <<MD
# Tugboat for iOS (Swift Package Manager)

Session capture for UIKit and SwiftUI apps, iOS 15 or later. This repository is a
read-only mirror of the iOS SDK in
[blendto/tugboat-mobile-sdk](https://github.com/blendto/tugboat-mobile-sdk), published
for Swift Package Manager. Open issues and pull requests there.

## Install

In Xcode: **File > Add Package Dependencies**, enter
\`https://github.com/blendto/tugboat-ios-sdk\`, and add the \`Tugboat\` library to your app
target. In a \`Package.swift\`:

\`\`\`swift
.package(url: "https://github.com/blendto/tugboat-ios-sdk", from: "$version"),
// in your target's dependencies:
.product(name: "Tugboat", package: "tugboat-ios-sdk"),
\`\`\`

Usage, configuration and privacy: see the
[SDK README](https://github.com/blendto/tugboat-mobile-sdk/blob/main/platforms/apple/Sources/Tugboat/README.md).
Changes: [CHANGELOG.md](CHANGELOG.md).

CocoaPods trunk is read-only from December 2, 2026: \`Tugboat\` 0.1.3 is the last pod.
New versions ship here only.

License: AGPL-3.0-only ([LICENSE](LICENSE)).
MD

echo "build-ios-mirror: Tugboat $version in $out ($(find "$out" -type f ! -path '*/.git/*' | wc -l | tr -d ' ') files)"
