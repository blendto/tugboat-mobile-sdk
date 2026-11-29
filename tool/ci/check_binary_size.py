#!/usr/bin/env python3
"""Flag binary-size regressions against the checked-in baseline (BLE-632).

    check_binary_size.py aar   [--update]   release AARs already built by build-android-runtime.sh
    check_binary_size.py apk CSV [--update] CSV from tool/ci/measure-android-size.sh
    check_binary_size.py apple CSV [--update] CSV from tool/ci/measure-apple-size.sh

A metric fails when it grows past the baseline by more than the larger of the
tolerance (default 5%) and the floor (default 16 KiB), so small modules do not
trip on a few bytes. Growth over the cap (default 64 KiB) fails whatever the
percentage, so a large AAR (5% of 2.4 MB is about 121 KiB) cannot take big steps.
Shrinking never fails; it is reported so the baseline
can be lowered with --update. Baseline: tool/ci/binary-size-baseline.csv
(`metric,bytes`).
"""
import argparse
import csv
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASELINE = ROOT / "tool/ci/binary-size-baseline.csv"
ANDROID = ROOT / "platforms/android"
AARS = {
    "capture-runtime": ANDROID / "capture-runtime/build/outputs/aar/capture-runtime-release.aar",
    "tugboat-android": ANDROID / "tugboat-android/build/outputs/aar/tugboat-android-release.aar",
    "tugboat-compose": ANDROID / "tugboat-compose/build/outputs/aar/tugboat-compose-release.aar",
    "tugboat-okhttp": ANDROID / "tugboat-okhttp/build/outputs/aar/tugboat-okhttp-release.aar",
}


def aar_metrics():
    out = {}
    for name, path in AARS.items():
        if not path.is_file():
            sys.exit(f"missing {path}: build it first (tool/ci/build-android-runtime.sh)")
        out[f"aar.{name}.file"] = path.stat().st_size
        per_abi = {}
        with zipfile.ZipFile(path) as z:
            for info in z.infolist():
                parts = info.filename.split("/")
                if parts[0] == "jni" and info.filename.endswith(".so"):
                    per_abi[parts[1]] = per_abi.get(parts[1], 0) + info.compress_size
        for abi, size in sorted(per_abi.items()):
            out[f"aar.{name}.so_compressed.{abi}"] = size
    return out


def read_csv(path):
    with open(path, newline="") as f:
        return list(csv.DictReader(f))


def apk_metrics(path):
    rows = {(r["variant"], r["abi"]): int(r["download_bytes"]) for r in read_csv(path)}
    pairs = {  # what a piece adds: variant minus the app without it
        "runtime": ("runtime", "base"),
        "tugboat_android": ("android", "base"),
        "okhttp_adapter": ("okhttp", "android-okhttp"),
        "compose_adapter": ("compose", "android-compose"),
    }
    out = {}
    for abi in ("arm64-v8a", "armeabi-v7a"):
        for metric, (with_piece, without) in pairs.items():
            out[f"apk.{metric}.download.{abi}"] = rows[(with_piece, abi)] - rows[(without, abi)]
    return out


def apple_metrics(path):
    rows = {r["variant"]: int(r["binary_bytes"]) for r in read_csv(path)}
    return {
        "apple.runtime.binary": rows["runtime"] - rows["base"],
        "apple.tugboat.binary": rows["tugboat"] - rows["base"],
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["aar", "apk", "apple"])
    ap.add_argument("csv", nargs="?")
    ap.add_argument("--update", action="store_true", help="write the measured values as the baseline")
    ap.add_argument("--tolerance-pct", type=float, default=5.0)
    ap.add_argument("--floor-bytes", type=int, default=16384)
    ap.add_argument("--cap-bytes", type=int, default=65536, help="absolute growth limit per metric")
    args = ap.parse_args()
    if args.mode != "aar" and not args.csv:
        ap.error(f"{args.mode} needs a CSV")
    measured = {"aar": aar_metrics, "apk": lambda: apk_metrics(args.csv), "apple": lambda: apple_metrics(args.csv)}[args.mode]()

    prefix = {"aar": "aar.", "apk": "apk.", "apple": "apple."}[args.mode]
    baseline = {}
    if BASELINE.is_file():
        baseline = {r["metric"]: int(r["bytes"]) for r in read_csv(BASELINE)}
    if args.update:
        baseline = {k: v for k, v in baseline.items() if not k.startswith(prefix)}
        baseline.update(measured)
        with open(BASELINE, "w", newline="") as f:
            f.write("metric,bytes\n")
            for k in sorted(baseline):
                f.write(f"{k},{baseline[k]}\n")
        print(f"baseline updated: {len(measured)} {args.mode} metrics")
        return 0

    failed = False
    for metric in sorted(measured):
        now = measured[metric]
        was = baseline.get(metric)
        if was is None:
            print(f"NEW    {metric}: {now} (not in the baseline; run with --update)")
            failed = True
            continue
        grew = now - was
        limit = min(max(was * args.tolerance_pct / 100, args.floor_bytes), args.cap_bytes)
        status = "FAIL" if grew > limit else ("ok" if grew >= -limit else "SHRUNK")
        failed |= status == "FAIL"
        print(f"{status:6} {metric}: {now} (baseline {was}, {grew:+d})")
    for metric in sorted(k for k in baseline if k.startswith(prefix) and k not in measured):
        print(f"GONE   {metric}: in the baseline, not measured")
        failed = True
    if failed:
        print("binary size check failed: grow only on purpose, then re-run with --update and commit the baseline", file=sys.stderr)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
