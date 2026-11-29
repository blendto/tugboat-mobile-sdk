#!/usr/bin/env bash
# Packs @tugboat-ai/react-native, installs the tarball into a fresh bare React Native
# app and builds it for the iOS simulator: the same path a customer takes, with no
# CocoaPods trunk entry for Tugboat (the package compiles its own native code from
# ios/vendor/). Needs macOS with Xcode, Node and CocoaPods.
#
#   bash tool/ci/build-react-native-ios-from-pack.sh [static|frameworks]
#
# `static` (default) is React Native's default linking; `frameworks` is
# `use_frameworks! :linkage => :static`. Set KEEP=1 to keep the scratch app.
set -euo pipefail
mode="${1:-static}"
case "$mode" in static | frameworks) ;; *) echo "usage: $0 [static|frameworks]" >&2; exit 2 ;; esac

root="$(cd "$(dirname "$0")/../.." && pwd)"
rn_version="${RN_VERSION:-0.88.1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/tugboat-rn-pack.XXXXXX")"
[[ "${KEEP:-}" == "1" ]] || trap 'rm -rf "$work"' EXIT
echo "Scratch directory: $work"

echo "::group::npm pack"
(cd "$root/sdks/react-native" && npm pack --pack-destination "$work")
echo "::endgroup::"
tarball="$(ls "$work"/tugboat-ai-react-native-*.tgz)"

echo "::group::Create a bare React Native $rn_version app"
cd "$work"
npx --yes @react-native-community/cli@20.2.0 init Consumer --version "$rn_version" \
  --pm npm --skip-install --skip-git-init --install-pods false
cd Consumer
npm install --no-audit --no-fund
npm install --no-audit --no-fund "$tarball"
echo "::endgroup::"

# The package must carry the native sources: nothing may come from trunk.
test -d node_modules/@tugboat-ai/react-native/ios/vendor/host || {
  echo "::error::The packed tarball has no ios/vendor/ host sources."
  exit 1
}

if [[ "$mode" == "frameworks" ]]; then
  export USE_FRAMEWORKS=static
  # The template Podfile reads USE_FRAMEWORKS (React Native 0.88): linkage is static or dynamic.
fi

echo "::group::pod install ($mode)"
cd ios
pod install
echo "::endgroup::"

if grep -q "^  - Tugboat (" Podfile.lock; then
  echo "::error::Podfile.lock lists a Tugboat pod: the package must not depend on trunk pods."
  exit 1
fi

echo "::group::xcodebuild ($mode)"
xcodebuild -workspace Consumer.xcworkspace -scheme Consumer -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/dd" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
echo "::endgroup::"
echo "Built Consumer from the packed tarball ($mode linking)."
