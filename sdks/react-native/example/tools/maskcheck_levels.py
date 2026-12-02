#!/usr/bin/env python3
"""BLE-781 check: does each `maskLevel` hide what it should IN THE CAPTURED FRAME?

Reads the newest frame the capture collector received for one launch of the example app's mask level lab
(`src/screens/MaskLevelLabScreen.tsx`) and counts the pixels of each element's colour. An element is present
when 150 or more pixels are within 60 of its colour on every channel (JPEG noise), absent at 12 or fewer.

  maskcheck_levels.py --out COLLECTOR_OUT --level allText --evidence DIR [--device "iPhone 18 Pro, iOS 27.2"] [--rn 0.88.1]

Writes DIR/<level>.jpg (the frame, as the SDK sent it) and merges the result into DIR/results.json.
Exit status 1 when an expectation fails. Needs macOS `sips`.
"""
import argparse
import glob
import json
import os
import shutil
import sys
import tempfile
import subprocess

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import maskdrive  # noqa: E402

COLOURS = {
    "cyan": (0x00, 0xFF, 0xFF),
    "yellow": (0xFF, 0xFF, 0x00),
    "text": (0xFF, 0x00, 0x00),
    "image": (0x00, 0xFF, 0x00),
    "plain": (0x00, 0x00, 0xFF),
    "secure": (0xFF, 0x80, 0x00),
    "email": (0x80, 0x00, 0xFF),
    "phone": (0x80, 0xFF, 0x00),
    "mark": (0xFF, 0x00, 0xFF),
}
TOLERANCE = 60

# present (P) or absent (A), per level. Controls and the sensitive mark do not depend on the level.
EXPECT = {
    "allTextAndMedia": dict(cyan="P", yellow="P", text="A", image="A", plain="A", secure="A", email="A", phone="A", mark="A"),
    "allText": dict(cyan="P", yellow="P", text="A", image="P", plain="A", secure="A", email="A", phone="A", mark="A"),
    "sensitiveInputsOnly": dict(cyan="P", yellow="P", text="P", image="P", plain="P", secure="A", email="A", phone="A", mark="A"),
}


def count(jpg, tmp):
    bmp = os.path.join(tmp, "f.bmp")
    subprocess.run(["sips", "-s", "format", "bmp", jpg, "--out", bmp], check=True, capture_output=True)
    counts = {name: 0 for name in COLOURS}
    total = 0
    for r, g, b in maskdrive.bmp_pixels(bmp):
        total += 1
        for name, (cr, cg, cb) in COLOURS.items():
            if abs(r - cr) <= TOLERANCE and abs(g - cg) <= TOLERANCE and abs(b - cb) <= TOLERANCE:
                counts[name] += 1
                break
    counts["total"] = total
    return counts


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--level", required=True, choices=sorted(EXPECT))
    ap.add_argument("--evidence", required=True)
    ap.add_argument("--device", default="")
    ap.add_argument("--rn", default="")
    args = ap.parse_args()

    frames = maskdrive.frames(args.out)
    if not frames:
        print("no frame received", file=sys.stderr)
        return 1
    frame = frames[-1]
    os.makedirs(args.evidence, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        counts = count(frame, tmp)
    diag = maskdrive.diagnostics(args.out)
    mode = list(diag.values())[-1] if diag else None
    failures = []
    for name, want in EXPECT[args.level].items():
        n = counts[name]
        ok = n >= 150 if want == "P" else n <= 12
        if not ok:
            failures.append(f"{name}: {n} px, expected {'present' if want == 'P' else 'absent'}")
    shutil.copy(frame, os.path.join(args.evidence, f"{args.level}.jpg"))
    path = os.path.join(args.evidence, "results.json")
    results = json.load(open(path)) if os.path.exists(path) else {"device": args.device, "rn": args.rn, "levels": {}}
    results["levels"][args.level] = {
        "pass": not failures,
        "counts": {k: v for k, v in counts.items() if k != "total"},
        "expect": EXPECT[args.level],
        "frames_received": len(frames),
        "capture_masking": mode,
        "failures": failures,
    }
    json.dump(results, open(path, "w"), indent=2)
    print(args.level, "PASS" if not failures else "FAIL", counts, mode)
    for f in failures:
        print("  ", f)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
