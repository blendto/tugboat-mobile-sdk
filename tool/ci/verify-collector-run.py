#!/usr/bin/env python3
"""Checks what a scripted end-to-end run sent to the local capture collector (BLE-697).

usage: verify-collector-run.py <run-dir> [--platform android|ios] [--min-taps N] [--min-scrolls N]
           [--min-routes N] [--expect-route SUBSTRING]... [--min-frames N] [--min-resolved-share F]
           [--no-lifecycle] [--profile react-native|flutter] [--expect-tap ID]... [--forbid-text TEXT]...

<run-dir> is the --out folder of tool/dev/capture-collector/capture_collector.py: requests.jsonl and
frames/<sessionId>/<n>.jpg. Standard library only. Exit 0 when every check passes, 1 when one fails
(each failure is printed as `FAIL: ...`), 2 when the folder cannot be read.

Checks:
  requests   no request was malformed (the collector marks those with `error`); at least one was received.
  sessions   at least one `session_start`, with a sessionId, device.platform (and --platform when given),
             appInfo and locale; every event and frame upload belongs to a started session.
  events     ids are unique; each has a sessionId, eventType, non-negative atMs and build.fingerprintSchemaVersion;
             atMs does not go backwards inside one session once events are ordered by arrival.
  taps       at least --min-taps `tap` interactions and --min-scrolls `scroll` interactions; every tap has a
             route key; at least --min-resolved-share of the taps (default 0.8) have a 16-hex targetFingerprint
             equal to targetAnchor.fingerprint, and a role; each --expect-tap ID was tapped: some tap's
             targetAnchor.canonicalPath has a segment named `<Type>#<ID>` (React Native puts the testID
             there, for example `Scrollable#cart-screen/Pressable#cart-continue-shipping`).
  routes     at least --min-routes `route_change` events, each with a route; each --expect-route
             substring appears in some route.
  lifecycle  `app_backgrounded` and `app_foregrounded` events (skipped by --no-lifecycle).
  frames     at least --min-frames frames uploaded; each has a positive width and height and `masked: true`;
             every uploaded file exists in the run folder and starts with the JPEG marker.
  forbidden  no request contains any --forbid-text value (for example a typed card number: a masked or
             sensitive field must never leave the device).

--profile (default react-native, which adds nothing to the checks above) selects extra checks for what
one SDK is known to send:
  flutter    (BLE-789) every event has `stream` (a string) and a boolean `enrichmentCandidate`; interactions
             have an integer `interactionSchema` and route_change events an integer `routeChangeSchema`;
             route names are Navigator paths (start with `/`); every route_change after the first has a
             `fromRoute`; session_start `appInfo` has `appId`, `packageName` equal to it and `installationId`;
             every frame has a `trigger` and a `resolvedBackend`. An event posted again unchanged (same id, same
             content) is a retry, not a duplicate: the SDK keeps a batch it got no response for (a timeout, or the
             network suspended while the app is in the background) and sends it again, so delivery is at least
             once. It is counted once and reported as a fact; the same id with other content still fails.
"""
import argparse
import json
import os
import re
import sys
from collections import Counter

FINGERPRINT = re.compile(r"^[0-9a-f]{16}$")
PROFILES = ("react-native", "flutter")


def load(run):
    path = os.path.join(run, "requests.jsonl")
    if not os.path.isfile(path):
        raise SystemExit(f"error: {path} not found (is this a capture_collector.py --out folder?)")
    requests = []
    with open(path) as f:
        for n, line in enumerate(f, 1):
            if line.strip():
                try:
                    requests.append(json.loads(line))
                except ValueError as e:
                    raise SystemExit(f"error: {path}:{n} is not JSON: {e}")
    return requests


def verify(run, platform=None, min_taps=5, min_scrolls=1, min_routes=3, expect_routes=(),
           min_frames=3, min_resolved_share=0.8, lifecycle=True, profile="react-native", forbid_text=(),
           expect_taps=()):
    """Returns (failures, facts): lists of strings."""
    requests = load(run)
    fails, facts = [], []
    fail = fails.append

    if not requests:
        return ["no requests were received by the collector"], facts
    bad = [r for r in requests if "error" in r]
    for r in bad[:3]:
        fail(f"malformed request to {r.get('path')}: {r['error']}")
    if len(bad) > 3:
        fail(f"... and {len(bad) - 3} more malformed requests")

    starts, events, uploads = [], [], []  # events are in arrival order, lifecycle posts included
    for r in requests:
        body = r.get("body")
        if not isinstance(body, dict):
            continue
        if r.get("path") == "/v1/sessions":
            events.append(body)
            if body.get("eventType") == "session_start":
                starts.append(body)
        elif r.get("path") == "/v1/events/batch":
            events.extend(e for e in body.get("events", []) if isinstance(e, dict))
        elif r.get("path") == "/v1/frames":
            uploads.append(body)

    retried = 0
    if profile == "flutter":
        events, retried = drop_identical_retries(events)

    # sessions
    started = {s.get("sessionId") for s in starts if s.get("sessionId")}
    if not started:
        fail("no session_start with a sessionId was received")
    for s in starts:
        sid = s.get("sessionId")
        plat = (s.get("device") or {}).get("platform")
        if not plat:
            fail(f"session_start {sid}: no device.platform")
        elif platform and plat != platform:
            fail(f"session_start {sid}: device.platform is {plat!r}, expected {platform!r}")
        for key in ("appInfo", "locale"):
            if not isinstance(s.get(key), dict) or not s[key]:
                fail(f"session_start {sid}: no {key}")
    facts.append(f"sessions: {len(started)}")
    stray = {e.get("sessionId") for e in events} | {u.get("sessionId") for u in uploads}
    stray -= started | {None}
    if started and stray:
        fail(f"events or frames for a session that never started: {sorted(map(str, stray))}")

    # events
    seen_ids, last_at = set(), {}
    for e in events:
        if e.get("eventType") == "session_start":
            continue
        who = f"{e.get('eventType')} {e.get('id')}"
        if not e.get("id"):
            fail(f"{who}: no id")
        elif e["id"] in seen_ids:
            fail(f"{who}: duplicate id")
        seen_ids.add(e.get("id"))
        if not e.get("sessionId"):
            fail(f"{who}: no sessionId")
        if not e.get("eventType"):
            fail(f"{who}: no eventType")
        at = e.get("atMs")
        if not isinstance(at, (int, float)) or isinstance(at, bool) or at < 0:
            fail(f"{who}: atMs {at!r} is not a non-negative number")
        schema = (e.get("build") or {}).get("fingerprintSchemaVersion")
        if not isinstance(schema, int):
            fail(f"{who}: build.fingerprintSchemaVersion {schema!r} is not an integer")
    # Ordering: batches can interleave streams, so only a large step backwards (a clock bug) fails.
    for e in events:
        sid, at = e.get("sessionId"), e.get("atMs")
        if isinstance(at, (int, float)) and sid is not None:
            if at + 60_000 < last_at.get(sid, 0):
                fail(f"{e.get('eventType')} {e.get('id')}: atMs {at} is over a minute before an earlier event ({last_at[sid]})")
            last_at[sid] = max(at, last_at.get(sid, 0))
    kinds = Counter(e.get("eventType") for e in events)
    facts.append("events: " + ", ".join(f"{t} {n}" for t, n in sorted(kinds.items(), key=lambda kv: str(kv[0]))))
    if retried:
        facts.append(f"events posted again unchanged (retries): {retried}")

    # taps and scrolls
    inter = [e for e in events if e.get("eventType") == "interaction"]
    taps = [e for e in inter if e.get("gesture") == "tap"]
    scrolls = [e for e in inter if e.get("gesture") == "scroll"]
    if len(taps) < min_taps:
        fail(f"{len(taps)} tap interactions, expected at least {min_taps}")
    if len(scrolls) < min_scrolls:
        fail(f"{len(scrolls)} scroll interactions, expected at least {min_scrolls}")
    resolved = 0
    for t in taps:
        anchor = t.get("targetAnchor") or {}
        fp = t.get("targetFingerprint")
        if not (t.get("routeKey") or t.get("route")):
            fail(f"tap {t.get('id')}: no route key")
        if fp and FINGERPRINT.match(fp) and fp == anchor.get("fingerprint") and anchor.get("role"):
            resolved += 1
    share = resolved / len(taps) if taps else 0.0
    facts.append(f"taps: {len(taps)} ({resolved} with a fingerprint), scrolls: {len(scrolls)}")
    if taps and share < min_resolved_share:
        fail(f"only {resolved} of {len(taps)} taps ({share:.0%}) have a fingerprint and role; expected {min_resolved_share:.0%}")
    tapped = {seg.split("#", 1)[1]
              for t in taps
              for seg in str((t.get("targetAnchor") or {}).get("canonicalPath") or "").split("/")
              if "#" in seg}
    for want in expect_taps:
        if want not in tapped:
            fail(f"no tap on {want!r}; tapped: {sorted(tapped)}")
    if expect_taps:
        facts.append(f"expected taps found: {sum(1 for w in expect_taps if w in tapped)} of {len(expect_taps)}")
    for s in scrolls:
        if not FINGERPRINT.match(s.get("targetFingerprint") or ""):
            fail(f"scroll {s.get('id')}: no 16-hex targetFingerprint")

    # routes
    routes = [e for e in events if e.get("eventType") == "route_change"]
    names = [e.get("route") for e in routes]
    if len(routes) < min_routes:
        fail(f"{len(routes)} route_change events, expected at least {min_routes}")
    for e in routes:
        if not e.get("route"):
            fail(f"route_change {e.get('id')}: no route")
    for want in expect_routes:
        if not any(want in str(n) for n in names):
            fail(f"no route_change to a route containing {want!r}; routes seen: {sorted(set(map(str, names)))}")
    facts.append("routes: " + " > ".join(str(n) for n in names))

    # lifecycle
    if lifecycle:
        for kind in ("app_backgrounded", "app_foregrounded"):
            if not kinds.get(kind):
                fail(f"no {kind} event")

    # frames
    frame_total = 0
    for u in uploads:
        metas = u.get("frameMetadata")
        files = u.get("files") or []
        if not isinstance(metas, list):
            fail(f"frame upload for {u.get('sessionId')}: frameMetadata is not a list")
            continue
        for m in metas:
            frame_total += 1
            if not (isinstance(m.get("width"), int) and m["width"] > 0 and isinstance(m.get("height"), int) and m["height"] > 0):
                fail(f"frame {m.get('id')}: width/height {m.get('width')}x{m.get('height')} is not positive")
            if m.get("masked") is not True:
                fail(f"frame {m.get('id')}: masked is {m.get('masked')!r}, expected true")
        if len(files) != len(metas):
            fail(f"frame upload for {u.get('sessionId')}: {len(files)} files for {len(metas)} frames")
        for x in files:
            p = os.path.join(run, x.get("file", ""))
            try:
                with open(p, "rb") as f:
                    head = f.read(3)
            except OSError:
                fail(f"frame file {x.get('file')} is missing")
                continue
            if head != b"\xff\xd8\xff":
                fail(f"frame file {x.get('file')} is not a JPEG")
    facts.append(f"frames: {frame_total}")
    if frame_total < min_frames:
        fail(f"{frame_total} frames uploaded, expected at least {min_frames}")

    # forbidden text
    for text in forbid_text:
        hits = sum(1 for r in requests if text in json.dumps(r.get("body"), ensure_ascii=False))
        if hits:
            fail(f"{hits} request(s) contain the forbidden text {text!r}")
    if forbid_text:
        facts.append(f"forbidden text checked: {len(forbid_text)} value(s)")

    if profile == "flutter":
        check_flutter(starts, events, routes, uploads, fail)
        facts.append("profile: flutter")
    return fails, facts


def drop_identical_retries(events):
    """Returns (events without a repeat of an event already seen unchanged, number dropped)."""
    first, kept, dropped = {}, [], 0
    for e in events:
        key = e.get("id")
        if key and key in first and first[key] == e:
            dropped += 1
            continue
        first.setdefault(key, e)
        kept.append(e)
    return kept, dropped


def check_flutter(starts, events, routes, uploads, fail):
    """Checks for what the Flutter SDK's collector mapper (collector_mapper.dart) sends."""
    for s in starts:
        info = s.get("appInfo") or {}
        sid = s.get("sessionId")
        if not info.get("appId"):
            fail(f"session_start {sid}: appInfo.appId is missing")
        elif info.get("packageName") != info["appId"]:
            fail(f"session_start {sid}: appInfo.packageName {info.get('packageName')!r} is not appInfo.appId {info['appId']!r}")
        if not info.get("installationId"):
            fail(f"session_start {sid}: appInfo.installationId is missing")
    for e in events:
        if e.get("eventType") == "session_start":
            continue
        who = f"{e.get('eventType')} {e.get('id')}"
        if not isinstance(e.get("stream"), str) or not e["stream"]:
            fail(f"{who}: stream {e.get('stream')!r} is not a non-empty string")
        if not isinstance(e.get("enrichmentCandidate"), bool):
            fail(f"{who}: enrichmentCandidate {e.get('enrichmentCandidate')!r} is not a boolean")
        if e.get("eventType") == "interaction" and not isinstance(e.get("interactionSchema"), int):
            fail(f"{who}: interactionSchema {e.get('interactionSchema')!r} is not an integer")
        if e.get("eventType") == "route_change" and not isinstance(e.get("routeChangeSchema"), int):
            fail(f"{who}: routeChangeSchema {e.get('routeChangeSchema')!r} is not an integer")
    for n, e in enumerate(routes):
        route = str(e.get("route"))
        if not route.startswith("/"):
            fail(f"route_change {e.get('id')}: route {route!r} is not a Navigator path (starting with /)")
        if n and not e.get("fromRoute"):
            fail(f"route_change {e.get('id')}: no fromRoute")
    for u in uploads:
        for m in u.get("frameMetadata") or []:
            for key in ("trigger", "resolvedBackend"):
                if not isinstance(m.get(key), str) or not m[key]:
                    fail(f"frame {m.get('id')}: {key} {m.get(key)!r} is not a non-empty string")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("run")
    p.add_argument("--platform", choices=["android", "ios"])
    p.add_argument("--min-taps", type=int, default=5)
    p.add_argument("--min-scrolls", type=int, default=1)
    p.add_argument("--min-routes", type=int, default=3)
    p.add_argument("--expect-route", action="append", default=[], metavar="SUBSTRING")
    p.add_argument("--min-frames", type=int, default=3)
    p.add_argument("--min-resolved-share", type=float, default=0.8)
    p.add_argument("--no-lifecycle", action="store_true")
    p.add_argument("--profile", choices=PROFILES, default="react-native")
    p.add_argument("--expect-tap", action="append", default=[], metavar="ID")
    p.add_argument("--forbid-text", action="append", default=[], metavar="TEXT")
    a = p.parse_args(argv)
    fails, facts = verify(a.run, a.platform, a.min_taps, a.min_scrolls, a.min_routes, a.expect_route,
                          a.min_frames, a.min_resolved_share, not a.no_lifecycle, a.profile, a.forbid_text,
                          a.expect_tap)
    for f in facts:
        print(f)
    for f in fails:
        print(f"FAIL: {f}")
    print(f"verify-collector-run: {'FAILED, ' + str(len(fails)) + ' problem(s)' if fails else 'ok'}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
