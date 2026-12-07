#!/usr/bin/env python3
"""Tests for verify-collector-run.py against tool/ci/fixtures/collector-run (a trimmed real
React Native run: one session, 8 taps, a scroll, 5 route changes, lifecycle events, 5 frames).
tool/ci/fixtures/collector-run-flutter is a trimmed run of the Flutter example app (BLE-789): what the Flutter SDK
sent to the local collector while a test drove the example through the shop flow (device metadata is made up).
Run: python3 tool/ci/test_verify_collector_run.py"""
import copy
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURE = os.path.join(HERE, "fixtures", "collector-run")
FLUTTER_FIXTURE = os.path.join(HERE, "fixtures", "collector-run-flutter")
SCRIPT = os.path.join(HERE, "verify-collector-run.py")
spec = importlib.util.spec_from_file_location("verify_collector_run", SCRIPT)
vcr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vcr)


def records(run=FIXTURE):
    return [json.loads(l) for l in open(os.path.join(run, "requests.jsonl"))]


class Verify(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.run_dir = os.path.join(self.tmp, "run")
        shutil.copytree(FIXTURE, self.run_dir)

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def write(self, recs):
        with open(os.path.join(self.run_dir, "requests.jsonl"), "w") as f:
            f.write("".join(json.dumps(r) + "\n" for r in recs))

    def mutate(self, fn):
        recs = copy.deepcopy(records())
        fn(recs)
        self.write(recs)

    def fails(self, **kw):
        return vcr.verify(self.run_dir, **kw)[0]

    def assertFails(self, needle, **kw):
        fails = self.fails(**kw)
        self.assertTrue(any(needle in f for f in fails), f"{needle!r} not in {fails}")

    def events(self, recs, kind=None, gesture=None):
        for r in recs:
            if r["path"] == "/v1/events/batch":
                for e in r["body"]["events"]:
                    if (kind is None or e["eventType"] == kind) and (gesture is None or e.get("gesture") == gesture):
                        yield e

    def test_fixture_passes(self):
        fails, facts = vcr.verify(self.run_dir, platform="android", min_taps=8, expect_routes=["Tabs/Home"])
        self.assertEqual(fails, [])
        self.assertTrue(any(f.startswith("frames: 5") for f in facts))

    def test_cli_exit_codes(self):
        ok = subprocess.run([sys.executable, SCRIPT, self.run_dir], capture_output=True, text=True)
        self.assertEqual(ok.returncode, 0, ok.stdout)
        self.assertIn("ok", ok.stdout)
        bad = subprocess.run([sys.executable, SCRIPT, self.run_dir, "--platform", "ios"], capture_output=True, text=True)
        self.assertEqual(bad.returncode, 1)
        self.assertIn("FAIL: session_start", bad.stdout)
        missing = subprocess.run([sys.executable, SCRIPT, os.path.join(self.tmp, "nope")], capture_output=True, text=True)
        self.assertNotEqual(missing.returncode, 0)
        self.assertIn("requests.jsonl not found", missing.stderr)

    def test_no_requests(self):
        self.write([])
        self.assertFails("no requests")

    def test_no_session_start(self):
        self.mutate(lambda r: r.__setitem__(slice(None), [x for x in r if x["path"] != "/v1/sessions"]))
        self.assertFails("no session_start")

    def test_wrong_platform(self):
        self.assertFails("expected 'ios'", platform="ios")

    def test_too_few_taps_and_scrolls(self):
        self.assertFails("tap interactions, expected at least 20", min_taps=20)
        self.assertFails("scroll interactions, expected at least 4", min_scrolls=4)

    def test_tap_without_fingerprint(self):
        def drop(recs):
            for e in self.events(recs, "interaction", "tap"):
                e.pop("targetFingerprint", None)
        self.mutate(drop)
        self.assertFails("have a fingerprint and role")

    def test_fingerprint_must_match_anchor(self):
        def change(recs):
            for e in self.events(recs, "interaction", "tap"):
                e["targetFingerprint"] = "0123456789abcdef"
        self.mutate(change)
        self.assertFails("have a fingerprint and role")

    def test_routes(self):
        self.assertFails("route containing 'Checkout'", expect_routes=["Checkout"])
        self.assertFails("route_change events, expected at least 9", min_routes=9)

    def test_missing_lifecycle(self):
        self.mutate(lambda r: [e.update(eventType="other") for e in self.events(r, "app_backgrounded")])
        self.assertFails("no app_backgrounded")
        self.assertEqual([f for f in self.fails(lifecycle=False) if "app_" in f], [])

    def test_no_frames(self):
        self.mutate(lambda r: r.__setitem__(slice(None), [x for x in r if x["path"] != "/v1/frames"]))
        self.assertFails("0 frames uploaded")

    def test_frame_file_missing_or_not_jpeg(self):
        files = sorted(os.path.join(dp, f) for dp, _, fs in os.walk(os.path.join(self.run_dir, "frames")) for f in fs)
        os.remove(files[0])
        open(files[1], "wb").write(b"not a jpeg")
        fails = self.fails()
        self.assertTrue(any("is missing" in f for f in fails), fails)
        self.assertTrue(any("is not a JPEG" in f for f in fails), fails)

    def test_unmasked_frame(self):
        def unmask(recs):
            for r in recs:
                if r["path"] == "/v1/frames":
                    r["body"]["frameMetadata"][0]["masked"] = False
                    return
        self.mutate(unmask)
        self.assertFails("masked is False")

    def test_malformed_request_and_duplicate_id(self):
        def break_it(recs):
            recs.append({"path": "/v1/events/batch", "error": "ValueError('x')", "rawBytes": 3})
            evs = [r for r in recs if r["path"] == "/v1/events/batch"][0]["body"]["events"]
            evs.append(copy.deepcopy(evs[0]))
        self.mutate(break_it)
        self.assertFails("malformed request")
        self.assertFails("duplicate id")

    def test_expect_tap(self):
        self.assertEqual(self.fails(expect_taps=["home-catalog", "catalog-tab-popular", "product-add-mini-crossbody"]), [])
        # An id that is only a prefix of a tapped one does not count.
        self.assertFails("no tap on 'home-cat'", expect_taps=["home-cat"])

        def retarget(recs):
            for e in self.events(recs, "interaction", "tap"):
                e["targetAnchor"]["canonicalPath"] = "Pressable#somewhere-else"
        self.mutate(retarget)
        self.assertFails("no tap on 'home-catalog'", expect_taps=["home-catalog"])

    def test_forbid_text(self):
        self.assertEqual(self.fails(forbid_text=["4242424242424242"]), [])

        def leak(recs):
            next(self.events(recs, "interaction", "tap"))["payload"]["text"] = "card 4242424242424242"
        self.mutate(leak)
        self.assertFails("1 request(s) contain the forbidden text '4242424242424242'", forbid_text=["4242424242424242"])

    def test_cli_expect_tap_and_forbid_text(self):
        args = [sys.executable, SCRIPT, self.run_dir, "--min-taps", "8", "--expect-tap", "home-catalog",
                "--forbid-text", "4242424242424242"]
        self.assertEqual(subprocess.run(args, capture_output=True).returncode, 0)
        args[-3] = "not-tapped"
        self.assertEqual(subprocess.run(args, capture_output=True).returncode, 1)

    def test_event_for_unknown_session(self):
        def stray(recs):
            next(self.events(recs, "route_change"))["sessionId"] = "session-other"
        self.mutate(stray)
        self.assertFails("never started")


class VerifyFlutter(unittest.TestCase):
    """--profile flutter, on the Flutter fixture. The react-native profile (the default) is unchanged."""

    ARGS = dict(platform="android", min_taps=8, min_routes=4, min_frames=5,
                expect_routes=["/catalog", "/cart", "/shipping", "/payment"], profile="flutter",
                forbid_text=["4242424242424242"])

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.run_dir = os.path.join(self.tmp, "run")
        shutil.copytree(FLUTTER_FIXTURE, self.run_dir)

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def mutate(self, fn):
        recs = records(self.run_dir)
        fn(recs)
        with open(os.path.join(self.run_dir, "requests.jsonl"), "w") as f:
            f.write("".join(json.dumps(r) + "\n" for r in recs))

    def events(self, recs, kind):
        for r in recs:
            bodies = r["body"]["events"] if r["path"] == "/v1/events/batch" else [r["body"]]
            for e in bodies if r["path"] != "/v1/frames" else []:
                if e["eventType"] == kind:
                    yield e

    def fails(self, **kw):
        return vcr.verify(self.run_dir, **dict(self.ARGS, **kw))[0]

    def assertFails(self, needle, **kw):
        fails = self.fails(**kw)
        self.assertTrue(any(needle in f for f in fails), f"{needle!r} not in {fails}")

    def test_fixture_passes(self):
        fails, facts = vcr.verify(self.run_dir, **self.ARGS)
        self.assertEqual(fails, [])
        self.assertIn("profile: flutter", facts)

    def test_cli_profile_and_forbid_text(self):
        cmd = [sys.executable, SCRIPT, self.run_dir, "--platform", "android", "--min-taps", "8", "--min-routes", "4",
               "--min-frames", "5", "--expect-route", "/payment", "--profile", "flutter", "--forbid-text", "4242424242424242"]
        ok = subprocess.run(cmd, capture_output=True, text=True)
        self.assertEqual(ok.returncode, 0, ok.stdout)
        bad = subprocess.run(cmd + ["--forbid-text", "com.example.example"], capture_output=True, text=True)
        self.assertEqual(bad.returncode, 1)
        self.assertIn("forbidden text 'com.example.example'", bad.stdout)

    def test_default_profile_is_react_native_and_expects_its_route_names(self):
        args = dict(self.ARGS, profile="react-native", expect_routes=["Catalog"])
        fails = vcr.verify(self.run_dir, **args)[0]
        self.assertEqual(len(fails), 1, fails)
        self.assertIn("route containing 'Catalog'", fails[0])

    def test_react_native_fixture_is_not_a_flutter_run(self):
        fails = vcr.verify(FIXTURE, profile="flutter")[0]
        self.assertTrue(any("is not a Navigator path" in f for f in fails), fails)
        self.assertEqual(vcr.verify(FIXTURE)[0], [])

    def test_forbidden_text_found_in_a_request(self):
        self.mutate(lambda r: next(self.events(r, "interaction")).__setitem__("payload", {"text": "4242424242424242"}))
        self.assertFails("forbidden text '4242424242424242'")

    def test_event_fields(self):
        self.mutate(lambda r: next(self.events(r, "interaction")).pop("stream"))
        self.assertFails("stream None")
        self.mutate(lambda r: next(self.events(r, "app_backgrounded")).__setitem__("enrichmentCandidate", "no"))
        self.assertFails("enrichmentCandidate 'no'")
        self.mutate(lambda r: next(self.events(r, "interaction")).pop("interactionSchema"))
        self.assertFails("interactionSchema None")

    def test_route_fields(self):
        self.mutate(lambda r: [e.pop("routeChangeSchema") for e in self.events(r, "route_change")])
        self.assertFails("routeChangeSchema None")
        def rename(recs):
            list(self.events(recs, "route_change"))[1]["route"] = "Catalog"
        self.mutate(rename)
        self.assertFails("is not a Navigator path")
        def drop_from(recs):
            list(self.events(recs, "route_change"))[2].pop("fromRoute")
        self.mutate(drop_from)
        self.assertFails("no fromRoute")

    def test_session_start_app_info(self):
        def mismatch(recs):
            next(self.events(recs, "session_start"))["appInfo"]["packageName"] = "com.other"
        self.mutate(mismatch)
        self.assertFails("packageName 'com.other'")
        self.mutate(lambda r: next(self.events(r, "session_start"))["appInfo"].pop("installationId"))
        self.assertFails("installationId is missing")

    def test_identical_retry_is_not_a_duplicate_but_changed_content_is(self):
        def retry(recs):
            batch = [r for r in recs if r["path"] == "/v1/events/batch"][-1]
            recs.append(copy.deepcopy(batch))
        self.mutate(retry)
        fails, facts = vcr.verify(self.run_dir, **self.ARGS)
        self.assertEqual(fails, [])
        self.assertTrue(any(f.startswith("events posted again unchanged") for f in facts), facts)
        # The React Native profile keeps treating a repeated id as a duplicate.
        react_native = vcr.verify(self.run_dir, **dict(self.ARGS, profile="react-native"))[0]
        self.assertTrue(any("duplicate id" in f for f in react_native), react_native)

        def change(recs):
            batch = [r for r in recs if r["path"] == "/v1/events/batch"][-1]
            batch["body"]["events"][0]["atMs"] += 1
        self.mutate(change)
        self.assertFails("duplicate id")

    def test_frame_metadata(self):
        def strip(recs):
            for r in recs:
                if r["path"] == "/v1/frames":
                    r["body"]["frameMetadata"][0].pop("resolvedBackend")
                    return
        self.mutate(strip)
        self.assertFails("resolvedBackend None")


if __name__ == "__main__":
    unittest.main()
