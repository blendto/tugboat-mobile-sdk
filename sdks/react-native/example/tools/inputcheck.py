#!/usr/bin/env python3
"""Device check for BLE-686: React Native text input taps, focus facts and masks, from what the collector received.

Drives the example app's Text input lab (`TextInputLabScreen.tsx`): a plain and a secure `TextInput`, each a saturated
MAGENTA box, and a YELLOW control bar. Nothing is wrapped in `<Tugboat.Sensitive>`: the masks are the SDK's own.

Checks, per step, on the newest captured frame: MAGENTA absent (the input, typed text and all, is masked), YELLOW present
(the frame was not masked whole). Then, over the whole run, from the collector's events: taps on an input have `TextInput`
in their anchor, focus gain and loss arrive as `focus` facts, and neither typed string is in any request body.

  inputcheck.py android --out COLLECTOR_OUT --evidence DIR [--serial S] [--pkg P]
  inputcheck.py ios --out COLLECTOR_OUT --evidence DIR --steps /tmp/rn-input-steps.txt [--device NAME]
  inputcheck.py events --out COLLECTOR_OUT          # print what was received, for a run done by hand

Android needs `adb reverse` to the collector and macOS `sips`; iOS is driven by `RnExampleUITests/testTextInputLab`.
"""
import argparse
import json
import os
import shutil
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import adbdrive  # noqa: E402
import maskdrive  # noqa: E402

TYPED = ("hello", "hunter2")
FRAME_OK = {"yellow": "present", "magenta": "absent"}
STEPS = ["lab-screen", "plain-focused-typed", "plain-left", "secure-focused-typed", "secure-left"]


def bodies(out):
    path = os.path.join(out, "requests.jsonl")
    rows = []
    if os.path.exists(path):
        for line in open(path):
            try:
                rows.append(json.loads(line))
            except ValueError:
                pass
    return rows


def events(out):
    found = []
    for row in bodies(out):
        body = row.get("body")
        if isinstance(body, dict):
            found.extend(body.get("events", []) or [])
    return found


def find_by_id(testid, tries=8):
    for _ in range(tries):
        for n in adbdrive.nodes():
            if (n["rid"] or "").endswith(testid):
                x1, y1, x2, y2 = n["box"]
                return (x1 + x2) // 2, (y1 + y2) // 2
        time.sleep(0.7)
    raise SystemExit(f"no node with id {testid!r}")


def check_events(out):
    """(problems, text input events, focus events)."""
    raw = "\n".join(json.dumps(r.get("body")) for r in bodies(out))
    problems = [f"typed text {t!r} appears in a request body" for t in TYPED if t in raw]
    taps, focus = [], []
    for ev in events(out):
        text = json.dumps(ev)
        if ev.get("eventType") == "capture_diagnostic":
            continue
        if "TextInput" in text:
            taps.append(ev)
        if '"focus' in text or "text_input" in text:
            focus.append(ev)
    kinds = [(e.get("payload") or {}).get("focus") for e in focus]
    anchors = [(e.get("targetAnchor") or {}).get("canonicalPath", "") for e in taps if e.get("eventType") == "interaction"]
    if not any("TextInput" in c for c in anchors):
        problems.append("no tap with a TextInput anchor")
    for want in ("text_input", "none"):
        if want not in kinds:
            problems.append(f"no focus fact {want!r}")
    return problems, taps, focus


def judge(counts, name):
    problems = []
    for colour, want in FRAME_OK.items():
        c = counts[colour]
        if want == "absent" and c > 12:
            problems.append(f"{colour} visible ({c}px)")
        if want == "present" and c < 150:
            problems.append(f"{colour} missing ({c}px)")
    return problems


def leave_step(run, name, action):
    """Losing focus changes no pixels, so it need not produce a frame: it is checked in the events."""
    action()
    time.sleep(4)
    run.results.append(dict(n=len(run.results) + 1, step=name, ok=True, note="no frame required"))
    print(f"{len(run.results):2d} DONE {name}")


def drive_android(a):
    run = maskdrive.Run(a.out, a.evidence)
    maskdrive.launch()
    run.step("lab-screen", lambda: adbdrive.tap(*adbdrive.find("Text input lab")), FRAME_OK)

    def type_in(testid, text):
        def go():
            adbdrive.tap(*find_by_id(testid))
            time.sleep(1.5)
            adbdrive.adb("shell", "input", "text", text)
        return go

    def leave():
        # Enter hides the keyboard but, on Android, the field keeps focus (as for a native EditText). Leaving the
        # screen is what takes focus away.
        adbdrive.adb("shell", "input", "keyevent", "66")
        time.sleep(1.5)
        adbdrive.adb("shell", "input", "keyevent", "4")

    run.step("plain-focused-typed", type_in("input-lab-plain", "hello"), FRAME_OK)
    run.step("secure-focused-typed", type_in("input-lab-secure", "hunter2"), FRAME_OK)
    leave_step(run, "left-the-screen", leave)
    adbdrive.adb("shell", "input", "keyevent", "3")
    time.sleep(4)
    adbdrive.adb("shell", "am", "force-stop", adbdrive.PKG)
    time.sleep(3)
    shutil.rmtree(run.tmp, ignore_errors=True)
    return run.results


def drive_ios(a):
    import maskcheck_ios

    steps = maskcheck_ios.read_steps(a.steps)
    tmp = os.path.join(a.evidence, ".tmp")
    os.makedirs(tmp, exist_ok=True)
    all_frames = [(os.path.getmtime(f), f) for f in maskdrive.frames(a.out)]
    results = []
    for i, st in enumerate(steps):
        nxt = min(steps[i + 1]["start"] if i + 1 < len(steps) else float("inf"), st["end"] + 2)
        window = [f for t, f in all_frames if st["start"] <= t < nxt]
        if not window and st["name"].endswith("-left"):  # losing focus changes no pixels: checked in the events
            results.append(dict(n=st["n"], step=st["name"], ok=True, note="no frame required"))
            print(f"{st['n']:2d} DONE {st['name']}")
            continue
        if not window:
            results.append(dict(n=st["n"], step=st["name"], ok=False, error="no frame received"))
            print(f"{st['n']:2d} FAIL {st['name']}: no frame received")
            continue
        jpg = window[-1]
        counts = maskdrive.count_colours(jpg, tmp)
        problems = judge(counts, st["name"])
        shutil.copy(jpg, os.path.join(a.evidence, f"{st['n']:02d}-{st['name']}.jpg"))
        results.append(dict(n=st["n"], step=st["name"], ok=not problems, counts=counts, problems=problems))
        print(f"{st['n']:2d} {'PASS' if not problems else 'FAIL'} {st['name']}: {counts} {problems or ''}")
    shutil.rmtree(tmp, ignore_errors=True)
    return results


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["android", "ios", "events"])
    ap.add_argument("--out", required=True)
    ap.add_argument("--evidence")
    ap.add_argument("--serial", default=adbdrive.SERIAL)
    ap.add_argument("--pkg", default=adbdrive.PKG)
    ap.add_argument("--steps")
    ap.add_argument("--device", default="iOS Simulator")
    a = ap.parse_args()
    if a.mode == "events":
        problems, taps, focus = check_events(a.out)
        for ev in taps + focus:
            print(json.dumps(ev)[:900])
        print(problems or "no typed text in any request body")
        return
    adbdrive.SERIAL, adbdrive.PKG = a.serial, a.pkg
    os.makedirs(a.evidence, exist_ok=True)
    results = drive_android(a) if a.mode == "android" else drive_ios(a)
    problems, taps, focus = check_events(a.out)
    json.dump(dict(frames=results, eventProblems=problems, textInputEvents=taps, focusEvents=focus),
              open(os.path.join(a.evidence, "results.json"), "w"), indent=2)
    print("events:", problems or "no typed text in any request body", f"({len(taps)} TextInput events, {len(focus)} focus events)")
    failed = [r for r in results if not r["ok"]]
    print(f"{len(results) - len(failed)}/{len(results)} frame steps passed")
    sys.exit(1 if failed or problems else 0)


if __name__ == "__main__":
    main()
