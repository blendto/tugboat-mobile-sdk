#!/usr/bin/env python3
"""iOS check for BLE-644: are the mask lab's sensitive regions masked IN THE CAPTURED FRAME?

The iOS counterpart of maskdrive.py (which drives Android with adb). iOS has no adb, so the app is driven by the
XCUITest `RnExampleUITests/testMaskLab`, which logs `STEP <n> <name> <start> <end>` (unix seconds) per step. This
script maps each step to the last frame the capture collector received between that step's start and the next
step's start, counts the same three saturated colours (reusing maskdrive.count_colours), and checks the same
expectations:

  MAGENTA  a plain view inside <Tugboat.Sensitive>. Only a mask hides it. Must be absent when masked.
  CYAN / YELLOW  plain control views outside any mask. Must be present, or the frame was masked whole.

  maskcheck_ios.py --out COLLECTOR_OUT --evidence DIR --steps /tmp/rn-mask-steps.txt --device "iPhone 17, iOS 27.2"

Needs macOS `sips`. Writes DIR/results.json and the checked frames as DIR/<n>-<step>.jpg.
"""
import argparse
import json
import os
import re
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import maskdrive  # noqa: E402

# step name (as the XCUITest logs it) -> expectations, the same ones maskdrive.py uses.
EXPECT = {
    "lab-screen": {"cyan": "present", "magenta": "absent"},
    "unwrap-marks-control": {"magenta": "present", "cyan": "present"},
    "wrap-marks-again": {"magenta": "absent", "cyan": "present"},
    "native-stack-push": {"magenta": "absent", "cyan": "present"},
    "cover-screen-transparent-modal": {"magenta": "absent", "cyan": "present"},
    "cover-closed": {"magenta": "absent", "cyan": "present"},
    "tabs-tab-a-active": {"magenta": "absent", "cyan": "present"},
    "tabs-tab-b-active": {"magenta": "absent", "yellow": "present", "cyan": "absent"},
    "relaunch-lab-screen": {"cyan": "present", "magenta": "absent"},
    "fail-closed-expect-missing-mark": {"cyan": "absent", "magenta": "absent"},
    "mark-released": {"cyan": "present", "magenta": "absent"},
    # A Modal's magenta view has no mark of its own: visible while nothing is wrong (the check can see it),
    # masked (the whole modal view, cyan included) while a mark is missing.
    "rn-modal-open": {"magenta": "present", "cyan": "present"},
    "rn-modal-closed": {"cyan": "present", "magenta": "absent"},
    "rn-modal-fail-closed-expect-missing-mark": {"magenta": "absent", "cyan": "absent"},
    "rn-modal-fail-closed-closed-and-released": {"cyan": "present", "magenta": "absent"},
}


def read_steps(path):
    steps = []
    for line in open(path):
        m = re.match(r"STEP (\d+) (\S+) ([\d.]+) ([\d.]+)", line.strip())
        if m:
            steps.append(dict(n=int(m.group(1)), name=m.group(2), start=float(m.group(3)), end=float(m.group(4))))
    return sorted(steps, key=lambda s: s["n"])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True, help="the collector's --out directory")
    ap.add_argument("--evidence", required=True)
    ap.add_argument("--steps", required=True, help="the STEP lines the XCUITest logged")
    ap.add_argument("--device", default="iOS Simulator")
    a = ap.parse_args()
    os.makedirs(a.evidence, exist_ok=True)
    tmp = os.path.join(a.evidence, ".tmp")
    os.makedirs(tmp, exist_ok=True)

    steps = read_steps(a.steps)
    if not steps:
        sys.exit("no STEP lines in " + a.steps)
    all_frames = [(os.path.getmtime(f), f) for f in maskdrive.frames(a.out)]
    results = []
    for i, st in enumerate(steps):
        # The step's frames arrive between its start (the tap asks for one) and shortly after its wait ends; a
        # later relaunch (a new session) must not leak into it. The last of them is the settled screen.
        nxt = min(steps[i + 1]["start"] if i + 1 < len(steps) else float("inf"), st["end"] + 2)
        window = [f for t, f in all_frames if st["start"] <= t < nxt]
        expect = EXPECT.get(st["name"], {})
        if not window:
            results.append(dict(n=st["n"], step=st["name"], ok=False, error="no frame received"))
            print(f"{st['n']:2d} FAIL {st['name']}: no frame received")
            continue
        jpg = window[-1]
        counts = maskdrive.count_colours(jpg, tmp)
        problems = []
        for colour, want in expect.items():
            c = counts[colour]
            if want == "absent" and c > 12:
                problems.append(f"{colour} visible ({c}px)")
            if want == "present" and c < 150:
                problems.append(f"{colour} missing ({c}px)")
        frame_no = re.search(r"(\d+)\.jpg$", jpg).group(1)
        shutil.copy(jpg, os.path.join(a.evidence, f"{st['n']:02d}-{st['name']}.jpg"))
        results.append(dict(n=st["n"], step=st["name"], ok=not problems, expect=expect, counts=counts,
                            frame=f"frame-{frame_no}", session=os.path.basename(os.path.dirname(jpg)),
                            framesInWindow=len(window), problems=problems))
        print(f"{st['n']:2d} {'PASS' if not problems else 'FAIL'} {st['name']}: {counts} {problems or ''}")

    diag = maskdrive.diagnostics(a.out)
    for r in results:
        r["coverageMode"], r["coverageReasons"] = diag.get((r.get("session"), r.get("frame")), (None, None))
    shutil.rmtree(tmp, ignore_errors=True)
    json.dump(dict(device=a.device, notADevice=True, steps=results), open(os.path.join(a.evidence, "results.json"), "w"), indent=2)
    failed = [r for r in results if not r["ok"]]
    print(f"{len(results) - len(failed)}/{len(results)} steps passed ({a.device}, not a device)")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
