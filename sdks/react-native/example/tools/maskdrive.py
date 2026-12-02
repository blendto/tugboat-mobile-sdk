#!/usr/bin/env python3
"""Device check for BLE-644: are the mask lab's sensitive regions masked IN THE CAPTURED FRAME?

Drives the example app's Mask lab on an Android device with `adb input` (targets found by text, as
adbdrive.py does) and, after each step, takes the newest frame the capture collector received and counts
pixels of three saturated colours:

  MAGENTA  a plain view inside <Tugboat.Sensitive>. Only a mask hides it. Must be absent when masked.
  CYAN / YELLOW  plain control views outside any mask. Must be present, or the frame was masked whole.

Needs: the collector running (`python3 tool/dev/capture-collector/capture_collector.py --port P --out OUT serve`),
`adb reverse tcp:3000 tcp:P`, and macOS `sips` (JPEG to BMP; no image library needed).

  maskdrive.py --out OUT --evidence DIR [--serial S] [--pkg P] [--level LEVEL] [--port PORT] [--single-screen]

`--level` (allTextAndMedia, allText or sensitiveInputsOnly) launches the app with
`tugboat-lab://start?maskLevel=LEVEL&collectorPort=PORT` (`src/tugboat.ts` reads it; `--port` is the
collector's port when 3000 is taken) and, after the navigation lab, runs the mask
level lab (`src/screens/MaskLevelLabScreen.tsx`): text, image, plain/secure/email/phone inputs and a mark,
each its own colour, checked against what the level must hide. `--single-screen` is for an app whose only
screen is that lab (a bare React Native 0.81 app): the navigation lab is skipped. Without `--level` the
original 11 steps run unchanged.

Writes DIR/results.json and the checked frames (small masked JPEGs) as DIR/<n>-<step>.jpg.
"""
import argparse
import glob
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import adbdrive  # noqa: E402


def bmp_pixels(path):
    data = open(path, "rb").read()
    offset = struct.unpack_from("<I", data, 10)[0]
    width, height, _planes, bpp = struct.unpack_from("<iiHH", data, 18)
    flip = height > 0
    height = abs(height)
    step = bpp // 8
    row = (width * step + 3) & ~3
    for y in range(height):
        base = offset + (height - 1 - y if flip else y) * row
        for x in range(width):
            b, g, r = data[base + x * step: base + x * step + 3]
            yield r, g, b


def count_colours(jpg, tmp):
    bmp = os.path.join(tmp, "f.bmp")
    subprocess.run(["sips", "-s", "format", "bmp", jpg, "--out", bmp], check=True, capture_output=True)
    total = magenta = cyan = yellow = 0
    for r, g, b in bmp_pixels(bmp):
        total += 1
        if r >= 150 and b >= 150 and g <= 90:
            magenta += 1
        elif g >= 150 and b >= 150 and r <= 90:
            cyan += 1
        elif r >= 150 and g >= 150 and b <= 90:
            yellow += 1
    return dict(total=total, magenta=magenta, cyan=cyan, yellow=yellow)


# The level lab's colours (`MaskLevelLabScreen.tsx`). A pixel counts for a colour when every channel is within
# TOLERANCE of it, which keeps the pairs that share a channel apart (JPEG smears edges, not whole fills).
LEVEL_COLOURS = dict(
    cyan=(0, 255, 255), yellow=(255, 255, 0), text=(255, 0, 0), image=(0, 255, 0), plain=(0, 0, 255),
    secure=(255, 128, 0), email=(128, 0, 255), phone=(128, 255, 0), mark=(255, 0, 255))
TOLERANCE = 45
LEVELS = ("allTextAndMedia", "allText", "sensitiveInputsOnly")
# What each level hides of the lab's elements. The mark is hidden at every level, and the two controls (cyan,
# yellow) are shown at every level: a missing one means the frame was masked whole.
HIDDEN = dict(
    allTextAndMedia=("text", "image", "plain", "secure", "email", "phone", "mark"),
    allText=("text", "plain", "secure", "email", "phone", "mark"),
    sensitiveInputsOnly=("secure", "email", "phone", "mark"),
)


def level_expect(level):
    return {c: ("absent" if c in HIDDEN[level] else "present") for c in LEVEL_COLOURS}


def count_level_colours(jpg, tmp):
    bmp = os.path.join(tmp, "f.bmp")
    subprocess.run(["sips", "-s", "format", "bmp", jpg, "--out", bmp], check=True, capture_output=True)
    counts = {name: 0 for name in LEVEL_COLOURS}
    for r, g, b in bmp_pixels(bmp):
        for name, (cr, cg, cb) in LEVEL_COLOURS.items():
            if abs(r - cr) <= TOLERANCE and abs(g - cg) <= TOLERANCE and abs(b - cb) <= TOLERANCE:
                counts[name] += 1
                break
    return counts


def frames(out):
    return sorted(glob.glob(os.path.join(out, "frames", "*", "*.jpg")), key=os.path.getmtime)


def diagnostics(out):
    """frame number -> (mode, reasons) from the capture_masking diagnostics the collector logged."""
    found = {}
    path = os.path.join(out, "requests.jsonl")
    if not os.path.exists(path):
        return found
    for line in open(path):
        try:
            body = json.loads(line).get("body") or {}
        except ValueError:
            continue
        for ev in body.get("events", []) if isinstance(body, dict) else []:
            p = ev.get("payload") or {}
            if ev.get("eventType") == "capture_diagnostic" and p.get("component") == "capture_masking":
                found[(re.sub(r"[^A-Za-z0-9_.-]", "_", str(body.get("sessionId") or ev.get("sessionId"))), p.get("frameId"))] = (
                    p.get("mode"), p.get("reasons"))
    return found


class Run:
    def __init__(self, out, evidence):
        self.out, self.evidence = out, evidence
        self.tmp = os.path.join(evidence, ".tmp")
        os.makedirs(self.tmp, exist_ok=True)
        self.results = []
        self.seen = len(frames(out))

    def newest_after(self, count_before, timeout=14):
        """Wait for a frame beyond [count_before], then for the capture to go quiet; return the last one."""
        deadline = time.time() + timeout
        while time.time() < deadline:
            fs = frames(self.out)
            if len(fs) > count_before:
                time.sleep(3)
                return frames(self.out)[-1]
            time.sleep(0.5)
        return None

    def step(self, name, action, expect, level_lab=False):
        """expect: colour -> 'absent' | 'present'. [level_lab]: count the level lab's palette."""
        before = len(frames(self.out))
        action()
        jpg = self.newest_after(before)
        n = len(self.results) + 1
        if jpg is None:
            self.results.append(dict(n=n, step=name, ok=False, error="no frame received"))
            print(f"{n:2d} FAIL {name}: no frame received")
            return
        counts = (count_level_colours if level_lab else count_colours)(jpg, self.tmp)
        ok = True
        problems = []
        for colour, want in expect.items():
            c = counts[colour]
            if want == "absent" and c > 12:
                ok = False
                problems.append(f"{colour} visible ({c}px)")
            if want == "present" and c < 150:
                ok = False
                problems.append(f"{colour} missing ({c}px)")
        frame_no = re.search(r"(\d+)\.jpg$", jpg).group(1)
        mode = reasons = None  # filled in at the end: the diagnostic can arrive after the next step
        shutil.copy(jpg, os.path.join(self.evidence, f"{n:02d}-{re.sub('[^a-z0-9]+', '-', name.lower()).strip('-')}.jpg"))
        session = os.path.basename(os.path.dirname(jpg))
        self.results.append(dict(n=n, step=name, ok=ok, expect=expect, counts=counts, frame=f"frame-{frame_no}", session=session,
                                 coverageMode=mode, coverageReasons=reasons, problems=problems))
        print(f"{n:2d} {'PASS' if ok else 'FAIL'} {name}: {counts} mode={mode} reasons={reasons} {problems or ''}")


def tap(text):
    return lambda: adbdrive.tap(*adbdrive.find(text))


def key_back():
    adbdrive.adb("shell", "input", "keyevent", "4")
    time.sleep(1.2)


LEVEL = None
PORT = None


def launch_component():
    out = adbdrive.adb("shell", "cmd", "package", "resolve-activity", "--brief", "-c", "android.intent.category.LAUNCHER",
                       adbdrive.PKG).strip().splitlines()
    return out[-1].strip()


def launch():
    adbdrive.adb("shell", "am", "force-stop", adbdrive.PKG)
    if LEVEL is None:
        adbdrive.adb("shell", "monkey", "-p", adbdrive.PKG, "-c", "android.intent.category.LAUNCHER", "1")
    else:
        # An explicit component with a VIEW intent: the app reads the level from the launch URL (src/tugboat.ts).
        adbdrive.adb("shell", "am", "start", "-n", launch_component(), "-a", "android.intent.action.VIEW",
                     "-d", f"'tugboat-lab://start?maskLevel={LEVEL}" + (f"&collectorPort={PORT}" if PORT else "") + "'")
    time.sleep(8)


def open_lab(run, name):
    run.step(name, tap("Mask lab"), {"cyan": "present", "magenta": "absent"})


def level_lab_steps(run, level, check_current=False):
    expect = level_expect(level)
    # Fail closed at every level: a mark expected and never created masks the React root view whole.
    closed = {c: "absent" for c in LEVEL_COLOURS}
    if check_current:
        # The first frame after a launch can come before the image has decoded: look at the next one.
        run.step(f"level lab at {level}", tap("Release missing mark"), expect, level_lab=True)
    run.step(f"level lab at {level}: fail closed, a mark expected and no native view", tap("Expect missing mark"), closed,
             level_lab=True)
    run.step(f"level lab at {level}: mark released", tap("Release missing mark"), expect, level_lab=True)


def main():
    global LEVEL, PORT
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--evidence", required=True)
    ap.add_argument("--serial", default=adbdrive.SERIAL)
    ap.add_argument("--pkg", default=adbdrive.PKG)
    ap.add_argument("--level", choices=LEVELS)
    ap.add_argument("--port", help="collector port to configure the app with (default: the app's 3000)")
    ap.add_argument("--single-screen", action="store_true")
    a = ap.parse_args()
    adbdrive.SERIAL, adbdrive.PKG, LEVEL, PORT = a.serial, a.pkg, a.level, a.port
    if a.single_screen and a.level is None:
        ap.error("--single-screen needs --level")
    os.makedirs(a.evidence, exist_ok=True)
    run = Run(a.out, a.evidence)

    if a.single_screen:
        launch()
        level_lab_steps(run, a.level, check_current=True)
        finish(a, run)
        return

    launch()
    # Overflowing children (a 30px sensitive view whose magenta child is drawn 90px tall below it) and a clipped
    # list row (a 220px row in a 100px viewport) are both on the lab screen.
    open_lab(run, "lab screen: overflowing children and a clipped list row")
    run.step("control: marks unwrapped, magenta must be visible", tap("Unwrap marks"), {"magenta": "present", "cyan": "present"})
    run.step("marks wrapped again (new native views)", tap("Wrap marks"), {"magenta": "absent", "cyan": "present"})
    run.step("native-stack push", tap("Push screen"), {"magenta": "absent", "cyan": "present"})
    key_back()
    run.step("covered stack screen: transparent modal over the lab", tap("Cover screen"), {"magenta": "absent", "cyan": "present"})
    run.step("cover closed", tap("Close cover"), {"magenta": "absent", "cyan": "present"})
    run.step("tabs: tab A active", tap("Lab tabs"), {"magenta": "absent", "cyan": "present"})
    # The tab bar button is under the label's text node: tap it by position (bottom right of a 720 x 1560 screen),
    # then a Pressable on tab B, which is what asks for a frame.
    adbdrive.tap(540, 1490)
    run.step("tabs: tab A inactive, tab B active", tap("Tab B action"), {"magenta": "absent", "yellow": "present", "cyan": "absent"})
    launch()
    open_lab(run, "relaunch: lab screen")
    run.step("fail closed: a mark expected, no native view ever created", tap("Expect missing mark"), {"cyan": "absent", "magenta": "absent"})
    run.step("mark released: the lab is unmasked again", tap("Release missing mark"), {"cyan": "present", "magenta": "absent"})
    if a.level is not None:
        run.step("open the level lab", tap("Level lab"), level_expect(a.level), level_lab=True)
        level_lab_steps(run, a.level)
    finish(a, run)


def finish(a, run):
    adbdrive.adb("shell", "input", "keyevent", "3")
    time.sleep(2)
    adbdrive.adb("shell", "am", "force-stop", adbdrive.PKG)
    shutil.rmtree(run.tmp, ignore_errors=True)
    time.sleep(3)
    diag = diagnostics(a.out)
    for r in run.results:
        r["coverageMode"], r["coverageReasons"] = diag.get((r.get("session"), r.get("frame")), (None, None))
    json.dump(run.results, open(os.path.join(a.evidence, "results.json"), "w"), indent=2)
    failed = [r for r in run.results if not r["ok"]]
    print(f"{len(run.results) - len(failed)}/{len(run.results)} steps passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
