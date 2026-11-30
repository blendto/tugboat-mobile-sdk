#!/usr/bin/env bash
# Runs package tests. Test files run in parallel; the wall-clock tap benchmark
# (tag `benchmark`) then runs alone so nothing competes with it for CPU.
# Set TUGBOAT_SKIP_BENCHMARKS=1 to leave the benchmark out, as CI does: its
# budgets are a local regression guard, not a gate for shared runners.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"

run_package() {
  local name="$1"
  cd "$root/sdks/flutter/packages/$name"
  if [ "$name" != tugboat ]; then
    flutter test .
    return
  fi
  flutter test --exclude-tags benchmark .
  # The code chain needs the TUGBOAT_CODE_ROOT define (a build-time constant,
  # here without a trailing slash, which the SDK adds) and creation tracking,
  # so its "on" and "tracking off" halves each have their own run. The plain
  # run above covers "define missing".
  # TUGBOAT_CODE_CHAIN_EXPECT makes a run fail if its groups were skipped.
  flutter test --dart-define=TUGBOAT_CODE_ROOT="$PWD/test/code_chain_app/lib" --dart-define=TUGBOAT_CODE_CHAIN_EXPECT=on test/code_chain_test.dart
  flutter test --no-track-widget-creation --dart-define=TUGBOAT_CODE_CHAIN_EXPECT=untracked test/code_chain_test.dart
  if [ "${TUGBOAT_SKIP_BENCHMARKS:-0}" != 1 ]; then
    flutter test -j 1 test/tap_resolution_benchmark_test.dart
  fi
}

case "${1:-all}" in
  all)
    run_package tugboat
    run_package tugboat_dio
    run_package tugboat_http
    run_package tugboat_build
    ;;
  tugboat | tugboat_dio | tugboat_http | tugboat_build)
    run_package "$1"
    ;;
  *)
    echo "usage: $0 [all|tugboat|tugboat_dio|tugboat_http|tugboat_build]" >&2
    exit 1
    ;;
esac
