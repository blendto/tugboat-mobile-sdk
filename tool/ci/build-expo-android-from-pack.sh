#!/usr/bin/env bash
# Packs @tugboat-ai/react-native, installs the tarball into a fresh Expo SDK 54 app (default
# template, Expo Router), runs `expo prebuild --platform android --clean` with the config plugin
# and builds the generated project's debug APK: the supported minimum (BLE-773, BLE-776).
# Until tugboat-android and tugboat-okhttp are on Maven Central, the app reads them from the
# repository's git-ignored .local-maven, which the caller must have filled first (the three
# publish tasks in sdks/react-native/README.md; react-native-android.yml does it).
#
#   bash tool/ci/build-expo-android-from-pack.sh
#
# Needs Node, a JDK 17 and an Android SDK. EXPO_SDK overrides the template dist-tag (default 54).
# Set KEEP=1 to keep the scratch app.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
sdk="${EXPO_SDK:-54}"
work="$(mktemp -d "${TMPDIR:-/tmp}/tugboat-expo-android.XXXXXX")"
[[ "${KEEP:-}" == "1" ]] || trap 'rm -rf "$work"' EXIT
echo "Scratch directory: $work"

test -d "$root/.local-maven/com/gettugboat/sdk/tugboat-android" || {
  echo "::error::.local-maven has no tugboat-android: publish the Android SDKs there first."
  exit 1
}

echo "::group::npm pack"
(cd "$root/sdks/react-native" && npm pack --pack-destination "$work")
echo "::endgroup::"
tarball="$(ls "$work"/tugboat-ai-react-native-*.tgz)"

echo "::group::Create an Expo SDK $sdk app"
cd "$work"
CI=1 npx --yes create-expo-app@5.0.0 Consumer --template "expo-template-default@sdk-$sdk" --no-install
cd Consumer
npm install --no-audit --no-fund
# The peer dependency is still react-native >=0.88 on main (lowered by the companion issue).
npm install --no-audit --no-fund --legacy-peer-deps "$tarball"
echo "::endgroup::"

echo "::group::Configure: config plugin, Tugboat.start and Expo Router navigation"
node -e '
const fs = require("fs");
const app = JSON.parse(fs.readFileSync("app.json", "utf8"));
app.expo.plugins = [...(app.expo.plugins || []), "@tugboat-ai/react-native"];
app.expo.android = { ...(app.expo.android || {}), package: "ai.tugboat.expoci" };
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

echo "::group::expo prebuild --platform android --clean"
npx expo prebuild --platform android --clean --no-install
grep -q '^newArchEnabled=true' android/gradle.properties || {
  echo "::error::The prebuilt project does not enable the New Architecture."
  exit 1
}
node -e '
const fs = require("fs");
const [file, repo] = process.argv.slice(1);
const src = fs.readFileSync(file, "utf8");
const out = src.replace(/allprojects\s*\{\s*repositories\s*\{/, (m) => `${m}\n    maven { url = uri("${repo}") }`);
if (out === src) { console.error("::error::Could not add .local-maven to " + file); process.exit(1); }
fs.writeFileSync(file, out);
' android/build.gradle "$root/.local-maven"
echo "::endgroup::"

echo "::group::Gradle assembleDebug"
cd android
./gradlew --no-daemon -PreactNativeArchitectures=x86_64 :app:assembleDebug
echo "::endgroup::"

apk="app/build/outputs/apk/debug/app-debug.apk"
test -f "$apk" || { echo "::error::No debug APK at $apk."; exit 1; }
# (no `grep -q`: it exits early and pipefail turns unzip's SIGPIPE into a failure)
unzip -l "$apk" | grep "libtugboat_engine.so" >/dev/null || {
  echo "::error::The APK has no libtugboat_engine.so: the Tugboat Android SDK was not packaged."
  exit 1
}
./gradlew --stop >/dev/null 2>&1 || true
echo "Built the Expo SDK $sdk app from the packed tarball (Android debug)."
