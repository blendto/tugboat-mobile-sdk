#!/usr/bin/env bash
# Usage: check-binary-size.sh aar [--update]
#        check-binary-size.sh apk <android-size.csv> [--update]
#        check-binary-size.sh apple <apple-size.csv> [--update]
#
# Compares sizes against tool/ci/binary-size-baseline.csv with a tolerance
# (the larger of 5% and 16 KiB, and never more than 64 KiB). `aar` needs only the release AARs `build-android-runtime.sh`
# already builds, so it costs CI nothing extra; `apk` and `apple` take the CSVs
# from measure-android-size.sh / measure-apple-size.sh (heavy: run by hand).
# See docs/performance/binary-size-and-cold-start.md.
set -euo pipefail
exec python3 -I "$(cd "$(dirname "$0")" && pwd)/check_binary_size.py" "$@"
