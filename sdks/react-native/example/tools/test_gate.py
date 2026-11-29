#!/usr/bin/env python3
"""BLE-730: tests of the verdict logic of gate.py on small synthetic run directories.
Run: python3 sdks/react-native/example/tools/test_gate.py   (plain unittest, no installs)"""
import contextlib
import io
import json
import os
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gate  # noqa: E402

SCRIPT = ["tap Home", "tap Like", "swipe 1 2 3 4 5", "tap Like", "tap Dismiss"]
# step -> (route, path); Dismiss is a Text onPress that resolves to nothing
CONTROLS = {
    "tap Home": ("Main", "Pressable#0"),
    "tap Like#1": ("Main", "Scrollable#0/Pressable#0"),
    "tap Like#2": ("Main", "Scrollable#0/Pressable#5"),
    "swipe 1 2 3 4 5": ("Main", "Scrollable#0"),
    "tap Dismiss": ("Main", None),
}


def event(i, step, route, path, fp, gesture, with_role=True):
    anchor = {"canonicalPath": path, "role": "button" if (path and with_role) else None}
    return {"eventType": "interaction", "sessionId": "s", "atMs": i, "gesture": gesture, "routeKey": route,
            "targetFingerprint": fp, "targetAnchor": anchor, "payload": {"position": {"xNorm": .5, "yNorm": .5}}}


def make_run(base, label, steps=SCRIPT, **kw):
    """One launch dir. kw: fp (dict name -> fingerprint), paths (dict name -> path), events (override list)."""
    d = f"{base}/{label}"
    os.makedirs(f"{d}/collector")
    open(f"{d}/steps.tsv", "w").write("".join(f"1.0\t{s}\n" for s in steps))
    fps = kw.get("fp", {})
    paths = kw.get("paths", {})
    like = 0
    events = []
    for i, s in enumerate(steps):
        name = s
        if s == "tap Like":
            like += 1
            name = f"tap Like#{like}"
        route, path = CONTROLS.get(name, ("Main", "Pressable#9"))
        path = paths.get(name, path)
        fp = fps.get(name, f"fp-{name}" if path else None)
        gesture = "scroll" if s.startswith("swipe") else "tap"
        events.append(event(i, s, route, path, fp, gesture))
    events = kw.get("events", events)
    body = {"path": "/v1/events/batch", "body": {"events": events}}
    open(f"{d}/collector/requests.jsonl", "w").write(json.dumps(body) + "\n")


class GateTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        self.script = f"{self.dir}/script.txt"
        open(self.script, "w").write("# a script\n" + "\n".join(SCRIPT) + "\n")
        self.allow = f"{self.dir}/allow.txt"
        self.allow_lines = ["unresolved * * tap Dismiss"]
        self.base = f"{self.dir}/runs"
        os.makedirs(self.base)

    def runs(self, oses=("android",), variants=("withid", "noid"), n=3, **kw):
        for o in oses:
            for v in variants:
                for i in range(1, n + 1):
                    make_run(self.base, f"{o}-{v}-{i}", **kw)

    def verdict(self, oses=("android",), n=3):
        # Like#1 / Like#2 are different rows with different fingerprints unless a test makes them collide
        open(self.allow, "w").write("\n".join(self.allow_lines) + "\n")
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = gate.main(self.base, self.allow, self.script, list(oses), ["withid", "noid"], n)
        return code, out.getvalue()

    def assertFails(self, text, **kw):
        code, out = self.verdict(**kw)
        self.assertEqual(code, 1, out)
        self.assertIn("GATE FAIL", out)
        self.assertIn(text, out)
        return out

    # ---- the clean pass ----
    def test_clean_pass(self):
        self.runs()
        code, out = self.verdict()
        self.assertEqual(code, 0, out)
        self.assertIn("GATE PASS", out)

    # ---- false-pass path 1: the repeated step is a collision ----
    def test_repeated_step_collision_fails_unless_allowlisted(self):
        same = {"fp": {"tap Like#1": "fp-like", "tap Like#2": "fp-like"}}
        self.runs(**same)
        self.assertFails("fp-like")
        self.allow_lines.append("shared-fingerprint android * tap Like#1 || tap Like#2")
        code, out = self.verdict()
        self.assertEqual(code, 0, out)
        self.assertIn("allowed shared fingerprint fp-like", out)

    def test_same_control_declares_a_true_repeat(self):
        self.runs(**{"fp": {"tap Like#1": "fp-like", "tap Like#2": "fp-like"}})
        self.allow_lines.append("same-control android * tap Like")
        code, out = self.verdict()
        self.assertEqual(code, 0, out)

    # ---- false-pass path 2: missing runs ----
    def test_missing_launch_fails(self):
        self.runs(n=2)
        self.assertFails("android-withid-3: run missing")

    def test_missing_os_fails(self):
        self.runs(oses=("android",))
        self.assertFails("ios-withid-1: run missing", oses=("android", "ios"))

    def test_run_dir_without_collector_output_fails(self):
        self.runs()
        os.remove(f"{self.base}/android-noid-2/collector/requests.jsonl")
        self.assertFails("android-noid-2: run missing")

    # ---- false-pass path 3: truncated launch ----
    def test_truncated_launch_fails(self):
        self.runs()
        shutil.rmtree(f"{self.base}/android-withid-1")
        make_run(self.base, "android-withid-1", steps=SCRIPT[:3])
        out = self.assertFails("android-withid-1: ran 3 of the script's 5 steps")
        self.assertIn("first difference at step 4", out)

    def test_lost_event_fails(self):
        self.runs()
        shutil.rmtree(f"{self.base}/android-noid-3")
        make_run(self.base, "android-noid-3", events=[event(0, "tap Home", "Main", "Pressable#0", "fp", "tap")])
        self.assertFails("android-noid-3: 5 steps but 1 interaction events")

    def test_event_of_the_wrong_gesture_fails(self):
        self.runs()
        shutil.rmtree(f"{self.base}/android-noid-3")
        evs = [event(i, s, "Main", "Pressable#0", f"fp{i}", "tap") for i, s in enumerate(SCRIPT)]  # swipe as a tap
        make_run(self.base, "android-noid-3", events=evs)
        self.assertFails("step 3 'swipe 1 2 3 4 5' recorded a tap event, expected scroll")

    # ---- false-pass path 4: unresolved taps ----
    def test_build_that_fingerprints_nothing_fails(self):
        self.runs(paths={s: None for s in CONTROLS})
        self.assertFails("'tap Home' resolved to no fingerprint or role")

    def test_unresolved_tap_must_be_allowlisted_by_step(self):
        self.runs(paths={"tap Home": None})
        self.assertFails("'tap Home' resolved to no fingerprint or role")
        self.allow_lines.append("unresolved * * tap Home")
        code, out = self.verdict()
        self.assertEqual(code, 0, out)

    def test_unresolved_allowlist_for_another_step_does_not_help(self):
        self.allow_lines = ["unresolved * * tap Dismiss"]
        self.runs(paths={"tap Home": None})
        self.assertFails("'tap Home'")

    # ---- the rest of the gate ----
    def test_unstable_fingerprint_fails(self):
        self.runs()
        shutil.rmtree(f"{self.base}/android-withid-2")
        make_run(self.base, "android-withid-2", fp={"tap Home": "other"})
        self.assertFails("step 1 'tap Home' changes fingerprint across launches")

    def test_noid_build_with_a_testid_fails(self):
        self.runs(paths={"tap Home": "Pressable#home-button"})
        self.assertFails("has a testID in its path")

    def test_noid_modal_window_is_not_a_testid(self):
        self.runs(paths={"tap Home": "Window#modal/Pressable#0"})
        code, out = self.verdict()
        self.assertEqual(code, 0, out)


class TabBarTest(unittest.TestCase):
    """BLE-738: a `# tab-bar <step>` is one control on every tab: one fingerprint and one route key."""
    STEPS = ["tap Tab", "tap Home", "tap Tab"]

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        self.base = f"{self.dir}/runs"
        os.makedirs(self.base)
        self.allow = f"{self.dir}/allow.txt"
        open(self.allow, "w").write("")

    def verdict(self, steps, declare="tap Tab", **kw):
        script = f"{self.dir}/script.txt"
        open(script, "w").write(("# tab-bar %s\n" % declare if declare else "") + "\n".join(steps) + "\n")
        for v in ("withid", "noid"):
            for i in (1, 2):
                make_run(self.base, f"android-{v}-{i}", steps=steps, **kw)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = gate.main(self.base, self.allow, script, ["android"], ["withid", "noid"], 2)
        return code, out.getvalue()

    def test_one_control_on_every_tab_passes(self):
        code, out = self.verdict(self.STEPS)
        self.assertEqual(code, 0, out)

    def test_a_route_key_that_follows_the_focused_tab_fails(self):
        events = [event(0, "tap Tab", "Tabs/Home", "Pressable#0", "fp", "tap"),
                  event(1, "tap Home", "Tabs/Home", "Pressable#9", "fp-home", "tap"),
                  event(2, "tap Tab", "Tabs/Feed", "Pressable#0", "fp", "tap")]
        code, out = self.verdict(self.STEPS, events=events)
        self.assertEqual(code, 1, out)
        self.assertIn("tab-bar step 'tap Tab' changes fingerprint or route key across tabs", out)

    def test_a_fingerprint_that_follows_the_focused_tab_fails(self):
        events = [event(0, "tap Tab", "Tabs", "Pressable#0", "fp-a", "tap"),
                  event(1, "tap Home", "Tabs", "Pressable#9", "fp-home", "tap"),
                  event(2, "tap Tab", "Tabs", "Pressable#0", "fp-b", "tap")]
        code, out = self.verdict(self.STEPS, events=events)
        self.assertEqual(code, 1, out)
        self.assertIn("changes fingerprint or route key across tabs", out)

    def test_without_testids_only_the_route_key_must_match(self):
        events = [event(0, "tap Tab", "Tabs", "Pressable#0", "fp-a", "tap"),
                  event(1, "tap Home", "Tabs", "Pressable#9", "fp-home", "tap"),
                  event(2, "tap Tab", "Tabs", "Pressable#5", "fp-b", "tap")]
        code, out = self.verdict(self.STEPS, events=events)
        self.assertEqual(code, 1, out)  # the withid launches still fail: one fingerprint per tab-bar button
        self.assertIn("android-withid-1", out)
        self.assertNotIn("android-noid-1: tab-bar", out)

    def test_a_tab_bar_step_tapped_once_fails(self):
        code, out = self.verdict(["tap Tab", "tap Home"])
        self.assertEqual(code, 1, out)
        self.assertIn("is tapped 1 time(s); it must be tapped from two tabs", out)

    def test_without_the_declaration_a_repeat_is_two_controls_sharing_a_fingerprint(self):
        code, out = self.verdict(self.STEPS, declare=None)
        self.assertEqual(code, 1, out)
        self.assertIn("is shared by", out)


if __name__ == "__main__":
    unittest.main()
