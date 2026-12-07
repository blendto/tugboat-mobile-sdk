#!/usr/bin/env bash
# Packs @tugboat-ai/react-native, installs the tarball into a fresh Expo SDK 58 app
# (default template, Expo Router), runs `expo prebuild --platform ios --clean` with the
# config plugin and builds the generated project for the iOS simulator. This is the
# path an Expo customer takes: no CocoaPods trunk entry for Tugboat, the package
# compiles its own native code from ios/vendor/. Needs macOS with Xcode, Node and
# CocoaPods. No expo-dev-client, no EAS (BLE-737).
#
#   bash tool/ci/build-expo-ios-from-pack.sh
#
# Set KEEP=1 to keep the scratch app. EXPO_SDK overrides the template dist-tag (default 58).
# For SDK 54 (the supported minimum, BLE-776) set EXPO_SDK=54 LEGACY_PEER_DEPS=1: the peer
# dependency is still react-native >=0.88. SDK 54 uses precompiled React Native.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
sdk="${EXPO_SDK:-58}"
work="$(mktemp -d "${TMPDIR:-/tmp}/tugboat-expo-pack.XXXXXX")"
[[ "${KEEP:-}" == "1" ]] || trap 'rm -rf "$work"' EXIT
echo "Scratch directory: $work"

echo "::group::npm pack"
(cd "$root/sdks/react-native" && npm pack --pack-destination "$work")
echo "::endgroup::"
tarball="$(ls "$work"/tugboat-ai-react-native-*.tgz)"

echo "::group::Create an Expo SDK $sdk app"
cd "$work"
CI=1 npx --yes create-expo-app@5.0.0 Consumer --template "expo-template-default@sdk-$sdk" --no-install
cd Consumer
npm install --no-audit --no-fund
npm install --no-audit --no-fund ${LEGACY_PEER_DEPS:+--legacy-peer-deps} "$tarball"
echo "::endgroup::"

test -d node_modules/@tugboat-ai/react-native/ios/vendor/host || {
  echo "::error::The packed tarball has no ios/vendor/ host sources."
  exit 1
}

echo "::group::Configure: config plugin, Tugboat.start and Expo Router navigation"
node -e '
const fs = require("fs");
const app = JSON.parse(fs.readFileSync("app.json", "utf8"));
app.expo.plugins = [...(app.expo.plugins || []), "@tugboat-ai/react-native"];
app.expo.ios = { ...(app.expo.ios || {}), bundleIdentifier: "ai.tugboat.expoci" };
fs.writeFileSync("app.json", JSON.stringify(app, null, 2));
'
layout=""
for candidate in src/app/_layout.tsx app/_layout.tsx; do
  [[ -f "$candidate" ]] && layout="$candidate" && break
done
test -n "$layout" || { echo "::error::The template has no Expo Router root layout."; exit 1; }
cat > "$layout" <<'TSX'
import { Stack, useNavigationContainerRef } from 'expo-router';
import { useEffect } from 'react';
import { Tugboat } from '@tugboat-ai/react-native';

Tugboat.start({
  collector: { baseUrl: 'http://localhost:3723', apiKey: 'ci' },
  app: { name: 'expo-ci' },
  enabled: true,
});

export default function RootLayout() {
  const ref = useNavigationContainerRef();
  useEffect(() => Tugboat.trackNavigation(ref), [ref]);
  return <Stack screenOptions={{ headerShown: false }} />;
}
TSX
echo "::endgroup::"

# A Release build bundles the JavaScript in an Xcode phase. The default template has
# `web.output: "server"`, so Expo Router also loads the root layout under react-native-web to
# build its server manifest; importing the package there used to throw (BLE-737).
echo "::group::Release JavaScript bundle (expo export:embed)"
CI=1 npx expo export:embed --platform ios --dev false --entry-file node_modules/expo-router/entry.js \
  --bundle-output "$work/release.jsbundle" --reset-cache
echo "::endgroup::"

echo "::group::expo prebuild --platform ios --clean"
npx expo prebuild --platform ios --clean --no-install
cd ios
# SDK 54 pods such as SDWebImage still declare iOS 9.0, which Xcode 27 rejects (supported
# range 15.0 and up). A stock app needs this in its Podfile post_install; later SDKs do not.
if [[ "$sdk" == 54 ]]; then
  node -e '
const fs = require("fs");
const src = fs.readFileSync("Podfile", "utf8");
const call = /react_native_post_install\([\s\S]*?\n\s*\)/;
if (!call.test(src)) { console.error("::error::The Podfile has no react_native_post_install call."); process.exit(1); }
const fix = (m) => m + `
    installer.pods_project.targets.each do |target|
      target.build_configurations.each do |c|
        c.build_settings["IPHONEOS_DEPLOYMENT_TARGET"] = "15.1" if c.build_settings["IPHONEOS_DEPLOYMENT_TARGET"].to_f < 15.0
      end
    end`;
fs.writeFileSync("Podfile", src.replace(call, fix));
'
fi
pod install
echo "::endgroup::"

if grep -Eq "^  - (Tugboat|TugboatCaptureRuntime) \(" Podfile.lock; then
  echo "::error::Podfile.lock lists a Tugboat or TugboatCaptureRuntime trunk pod: the package must not depend on trunk pods."
  exit 1
fi
grep -q "TugboatReactNative" Podfile.lock || {
  echo "::error::Podfile.lock has no TugboatReactNative pod: autolinking did not pick the package up."
  exit 1
}

echo "::group::xcodebuild"
workspace="$(ls -d ./*.xcworkspace | head -n1)"
workspace="${workspace#./}"
scheme="${workspace%.xcworkspace}"
xcodebuild -workspace "$workspace" -scheme "$scheme" -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/dd" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
echo "::endgroup::"
echo "Built the Expo SDK $sdk app from the packed tarball."
