#!/usr/bin/env bash
# Compiles the React Native Swift route matcher (sdks/react-native/ios/ReactNativeRoutes.swift) and runs
# ReactNativeRoutesTests against the shared conformance fixtures (conformance/network/route_patterns.json
# and conformance/url_path_vectors.json), the same files Android's RoutePatternsTest and `npm test` run.
# Needs macOS with Xcode (XCTest). BLE-752.
#
#   bash tool/ci/test-react-native-swift-routes.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/tugboat-rn-routes.XXXXXX")"
[[ "${KEEP:-}" == "1" ]] || trap 'rm -rf "$work"' EXIT

# The test file finds conformance/ six path components above itself (it sits at
# sdks/react-native/example/ios/RnExampleTests/ in the repository), and #filePath keeps a symlink's own
# path. So the scratch package mirrors that layout with copies of the two Swift files and a symlink to
# the real conformance/ directory; the files under test are not edited.
tests="$work/sdks/react-native/example/ios/RnExampleTests"
mkdir -p "$tests"
cp "$root/sdks/react-native/ios/ReactNativeRoutes.swift" "$tests/"
cp "$root/sdks/react-native/example/ios/RnExampleTests/ReactNativeRoutesTests.swift" "$tests/"
ln -s "$root/conformance" "$work/conformance"
cat > "$work/Package.swift" <<'SWIFT'
// swift-tools-version:5.9
import PackageDescription
let package = Package(
  name: "RoutesTests",
  targets: [.testTarget(name: "RoutesTests", path: "sdks/react-native/example/ios/RnExampleTests")]
)
SWIFT
cd "$work"
swift test 2>&1 | tee "$work/out.txt"
# Guard against a run that compiled but found no tests.
grep -Eq "Executed [1-9][0-9]* tests?, with 0 failures" "$work/out.txt"
