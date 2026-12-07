#!/usr/bin/env bash
# BLE-789: end-to-end run of the Flutter example app on a RUNNING Android emulator or iOS simulator.
# A thin wrapper over tool/ci/run-rn-e2e.sh (collector, install, Maestro, verifier, output folder are all
# the same): it sets the example's application id, its flow
# (sdks/flutter/packages/tugboat/example/e2e/flutter-shop-flow.yaml) and the Flutter verifier profile.
#
#   bash tool/ci/run-flutter-e2e.sh <android|ios> --app <app-release.apk | Runner.app> [--out DIR]
#                                   [--device <adb serial | simulator udid>] [--flow FILE] [--port N]
#
# Exit: 0 both pass, 1 the flow or the verifier failed, 2 could not run. Options, needs and output are those
# of run-rn-e2e.sh (the collector on 127.0.0.1:3000, `adb reverse` on Android; the iOS port must be 3000).
# Build the app with tool/ci/build-flutter-e2e-app.sh: its collector URL is compiled in.
# Writes to --out (default ./rn-e2e-out; pass --out): collector/, collector.log, maestro-report.xml, maestro/, verify.txt.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"

# The card number the flow types into the Payment screen's tugboatSensitive field must not be in anything sent.
export E2E_PACKAGE=com.example.example
export E2E_VERIFY_ARGS="--profile flutter --min-taps 8 --min-scrolls 1 --min-routes 4 \
--expect-route /catalog --expect-route /cart --expect-route /shipping --expect-route /payment \
--min-frames 5 --forbid-text 4242424242424242"

# The default flow comes before the caller's options, so a --flow of theirs wins.
platform="${1:-}"; [ $# -gt 0 ] && shift
case "$platform" in
  android | ios) ;;
  *) sed -n '2,/^set -/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
exec bash "$here/run-rn-e2e.sh" "$platform" \
  --flow "$root/sdks/flutter/packages/tugboat/example/e2e/flutter-shop-flow.yaml" "$@"
