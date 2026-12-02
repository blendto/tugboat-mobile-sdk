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
# RN_VERSION picks the React Native version (default 0.88.1). For 0.81 (the supported minimum,
# BLE-773, BLE-776) set RN_VERSION=0.81.6 LEGACY_PEER_DEPS=1: the peer dependency is still
# react-native >=0.88, and the 0.81 `fmt` pod needs C++17 on Xcode 27 (added to the Podfile).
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
npm install --no-audit --no-fund ${LEGACY_PEER_DEPS:+--legacy-peer-deps} "$tarball"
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

# Stock React Native 0.81 builds `fmt` from source; Xcode 27's clang rejects it in C++20
# (consteval in format-inl.h). A stock app needs this line in its Podfile post_install.
if [[ "$rn_version" == 0.81.* ]]; then
  # Appended after react_native_post_install, which sets C++20 on every pod.
  node -e '
const fs = require("fs");
const src = fs.readFileSync("ios/Podfile", "utf8");
const call = /react_native_post_install\([\s\S]*?\n\s*\)/;
if (!call.test(src)) { console.error("::error::The 0.81 Podfile has no react_native_post_install call."); process.exit(1); }
const fix = (m) => m + `
    installer.pods_project.targets.each do |target|
      next unless target.name == "fmt"
      target.build_configurations.each { |c| c.build_settings["CLANG_CXX_LANGUAGE_STANDARD"] = "c++17" }
    end`;
fs.writeFileSync("ios/Podfile", src.replace(call, fix));
'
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
