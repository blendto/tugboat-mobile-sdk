#!/usr/bin/env python3
"""Measures one nested navigator walk from a capture collector run.

    python3 tool/dev/nested-nav-walk/analyze_walk.py <sample> <collector-out-dir> [--json]

`<sample>` is android-views, swiftui, flutter or flutter-stateful. Reads
`requests.jsonl` written by tool/dev/capture-collector and takes the newest
session that has taps (or `--session <id>`).

**Taps and steps.** The session's taps, in `atMs` order, are the walk's
steps, one each. Each tap is checked against its step's `tap`: a tagged tap
carries `targetAnchor.tagFingerprint`, the first 16 hex of
sha256("routeKey=<the tap's routeKey>|tag=<tag>"), which must equal the
fingerprint of the step's `tap`. A tap with no tag (the SwiftUI tab bar) is
`unchecked`. A wrong tag, or more or fewer taps than steps, makes the walk
**invalid**: the script still prints the rows and exits 1.

**Route changes and steps.** A route_change whose `causeEventId` names a tap
of the session belongs to that tap's step. Any other route_change belongs to
the step of the last tap before it (by `atMs`); one before the first tap is
a startup change. A change attributed by its cause to an earlier step than
its time window says is counted as `late`.

**Cause.** Per change: `linked` (`causeEventId` is its step's tap), `none`
(no `causeEventId`), or `other (<id>)` (it names something else: another
interaction, or an event not in the session). Counted separately.

Per change it also prints the changed navigator (the engine id, from the
`routeStack` entry of the new route, and the sample's navigator from
`walk.json`), the tap's navigator (the one holding the step's `tapScreen`),
and how they are related. The wire format carries no `parentNavigatorId`,
so the tree comes from `walk.json`.

It also counts `session_start` (session posts, and route changes with
`navigation: session_start`), lists the startup route changes, and every
`route_push` that is the first route a navigator showed in the session.

Standard library only.
"""

from __future__ import annotations

import argparse
import bisect
import hashlib
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SAMPLES = ["android-views", "swiftui", "flutter", "flutter-stateful"]


def load(run: Path) -> tuple[list[dict], list[dict]]:
    """(events, session posts), each de-duplicated by id or content."""
    events: dict[str, dict] = {}
    sessions: dict[str, dict] = {}
    with (run / "requests.jsonl").open() as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            req = json.loads(line)
            body = req.get("body")
            if not isinstance(body, dict):
                continue
            if req.get("path") == "/v1/sessions":
                sessions.setdefault(json.dumps(body, sort_keys=True), body)
                continue
            for ev in body.get("events") or []:
                if isinstance(ev, dict) and ev.get("eventType"):
                    events.setdefault(ev.get("id") or json.dumps(ev, sort_keys=True), ev)
    return list(events.values()), list(sessions.values())


def is_tap(ev: dict) -> bool:
    return ev.get("eventType") == "interaction" and ev.get("gesture") == "tap"


def tag_fingerprint(route_key: str, tag: str) -> str:
    """The SDKs' identityParts hash of {routeKey, tag}."""
    return hashlib.sha256(f"routeKey={route_key}|tag={tag}".encode()).hexdigest()[:16]


def engine_navigator(ev: dict) -> str | None:
    """The engine id of the navigator that changed: the new route's routeStack entry."""
    stack = ev.get("routeStack") or []
    for entry in reversed(stack):
        if entry.get("route") == ev.get("route"):
            return entry.get("navigatorId")
    return stack[-1].get("navigatorId") if stack else None


class Tree:
    def __init__(self, navigators: dict) -> None:
        self.parent = {k: v.get("parent") for k, v in navigators.items()}
        self.by_route = {r: k for k, v in navigators.items() for r in v.get("routes", [])}

    def of(self, route: str | None) -> str | None:
        return self.by_route.get(route or "")

    def ancestors(self, nav: str) -> list[str]:
        out: list[str] = []
        cur: str | None = nav
        while cur and cur not in out:
            out.append(cur)
            cur = self.parent.get(cur)
        return out

    def relation(self, tap_nav: str | None, changed: str | None) -> str:
        if not tap_nav or not changed:
            return "unknown"
        if tap_nav == changed:
            return "same"
        if changed in self.ancestors(tap_nav):
            return "ancestor"
        if tap_nav in self.ancestors(changed):
            return "descendant"
        return "sibling"


def check_tap(tap: dict, step: dict | None) -> str:
    """`ok`, `unchecked` (no tag recorded) or `mismatch`."""
    if step is None:
        return "extra"
    recorded = (tap.get("targetAnchor") or {}).get("tagFingerprint")
    if not recorded:
        return "unchecked"
    return "ok" if recorded == tag_fingerprint(tap.get("routeKey") or "", step["tap"]) else "mismatch"


def analyse(sample: str, run: Path, walk: dict, session: str | None) -> dict:
    events, session_posts = load(run)
    if session is None:
        with_taps = [e.get("sessionId") for e in sorted(events, key=lambda e: e.get("triggeredAt", "")) if is_tap(e)]
        if not with_taps:
            sys.exit(f"{run}: no taps recorded")
        session = with_taps[-1]
    events = sorted((e for e in events if e.get("sessionId") == session), key=lambda e: e.get("atMs", 0))
    starts = [s for s in session_posts if s.get("sessionId") == session and s.get("eventType") == "session_start"]
    tree = Tree(walk["navigators"][sample])
    steps = walk["steps"]

    taps = [e for e in events if is_tap(e)]
    tap_step = {t["id"]: i for i, t in enumerate(taps)}
    tap_times = [t.get("atMs", 0) for t in taps]
    tap_checks = [
        {"step": i + 1, "tap": steps[i]["tap"] if i < len(steps) else None, "routeKey": t.get("routeKey"), "check": check_tap(t, steps[i] if i < len(steps) else None)}
        for i, t in enumerate(taps)
    ]
    invalid: list[str] = []
    if len(taps) != len(steps):
        invalid.append(f"{len(taps)} taps recorded for {len(steps)} steps")
    invalid += [f"step {c['step']}: the tap's tag is not {c['tap']} (route key {c['routeKey']})" for c in tap_checks if c["check"] == "mismatch"]

    rows: list[dict] = []
    startup: list[dict] = []
    first_pushes: list[dict] = []
    seen_navigators: set[str | None] = set()
    seeds = 0
    for ev in events:
        if ev.get("eventType") != "route_change":
            continue
        nav = engine_navigator(ev)
        navigation = ev.get("navigation")
        logical = tree.of(ev.get("route"))
        cause = ev.get("causeEventId")
        # The step by time: the last tap at or before the change.
        by_time = bisect.bisect_right(tap_times, ev.get("atMs", 0)) - 1
        index = tap_step.get(cause, by_time) if cause else by_time
        if navigation == "session_start":
            seeds += 1
        if nav not in seen_navigators:
            seen_navigators.add(nav)
            if navigation == "route_push":
                first_pushes.append({"navigatorId": nav, "navigator": logical, "route": ev.get("route"), "atMs": ev.get("atMs"), "step": index + 1 if index >= 0 else None})
        if index < 0:
            startup.append({"navigation": navigation, "route": ev.get("route"), "navigatorId": nav, "navigator": logical, "atMs": ev.get("atMs")})
            continue
        tap = taps[index]
        step = steps[index] if index < len(steps) else {"step": index + 1, "case": "extra tap", "tapScreen": None}
        tap_nav = tree.of(step.get("tapScreen"))
        if cause is None:
            status = "none"
        elif cause == tap["id"]:
            status = "linked"
        else:
            status = "other"
        rows.append({
            "step": step["step"],
            "case": step["case"],
            "tapScreen": step.get("tapScreen"),
            "tapNavigator": tap_nav,
            "tapRoute": tap.get("route"),
            "tapRouteKey": tap.get("routeKey"),
            "navigation": navigation,
            "route": ev.get("route"),
            "changedNavigatorId": nav,
            "changedNavigator": logical,
            "relation": tree.relation(tap_nav, logical),
            "cause": status,
            "causeEventId": cause,
            "late": index != by_time,
            "dtMs": (ev.get("atMs") or 0) - (tap.get("atMs") or 0),
        })

    return {
        "sample": sample,
        "run": str(run),
        "session": session,
        "valid": not invalid,
        "invalidReasons": invalid,
        "taps": len(taps),
        "tapChecks": tap_checks,
        "tapCausedRouteChanges": len(rows),
        "linked": sum(r["cause"] == "linked" for r in rows),
        "none": sum(r["cause"] == "none" for r in rows),
        "other": sum(r["cause"] == "other" for r in rows),
        "late": sum(r["late"] for r in rows),
        "stepsWithoutRouteChange": [s["step"] for s in steps if not any(r["step"] == s["step"] for r in rows)],
        "rows": rows,
        "sessionStartPosts": len(starts),
        "sessionStartRouteChanges": seeds,
        "startupRouteChanges": startup,
        "firstScreenPushes": first_pushes,
    }


def render(r: dict) -> str:
    out = [f"{r['sample']}: session {r['session']} ({r['run']})", ""]
    if r["valid"]:
        out.append("Walk valid: every step has one tap, and every tagged tap hit its step's button.")
    else:
        out.append("**WALK INVALID**: " + "; ".join(r["invalidReasons"]) + ".")
    unchecked = [str(c["step"]) for c in r["tapChecks"] if c["check"] == "unchecked"]
    if unchecked:
        out.append(f"Taps without a tag (not checked): step {', '.join(unchecked)}.")
    out.append(
        f"Taps: {r['taps']}. Tap-caused route_change: {r['tapCausedRouteChanges']}: "
        f"linked {r['linked']}, none {r['none']}, other {r['other']}. Attributed to an earlier step by their cause (late): {r['late']}."
    )
    if r["stepsWithoutRouteChange"]:
        out.append(f"Steps with no route_change: {', '.join(map(str, r['stepsWithoutRouteChange']))}.")
    out += [
        "",
        "| Step | Case | Tap screen (navigator) | Tap route / key | Change | Changed navigator | Relation | Cause | dt ms |",
        "|---|---|---|---|---|---|---|---|---|",
    ]
    for x in r["rows"]:
        cause = {"linked": "linked", "none": "**none**"}.get(x["cause"], f"**other** ({x['causeEventId']})")
        if x["late"]:
            cause += " (late)"
        out.append(
            f"| {x['step']} | {x['case']} | {x['tapScreen']} ({x['tapNavigator']}) | {x['tapRoute']} / {x['tapRouteKey']} | "
            f"{x['navigation']} {x['route']} | {x['changedNavigator']} ({x['changedNavigatorId'] or 'no routeStack'}) | {x['relation']} | "
            f"{cause} | {x['dtMs']} |"
        )
    out += ["", f"session_start posts: {r['sessionStartPosts']}; route_change with navigation session_start: {r['sessionStartRouteChanges']}"]
    out.append("Route changes before the first tap:")
    out += [f"- {s['navigation']} {s['route']} on {s['navigator']} ({s['navigatorId']}) at {s['atMs']} ms" for s in r["startupRouteChanges"]]
    out.append(f"First route of a navigator recorded as route_push (BLE-928): {len(r['firstScreenPushes'])}")
    out += [f"- {p['route']} on {p['navigator']} ({p['navigatorId']}) at {p['atMs']} ms, step {p['step']}" for p in r["firstScreenPushes"]]
    return "\n".join(out)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("sample", choices=SAMPLES)
    parser.add_argument("run", type=Path, help="capture collector --out directory")
    parser.add_argument("--walk", type=Path, default=HERE / "walk.json")
    parser.add_argument("--session", help="sessionId (default: the newest session with taps)")
    parser.add_argument("--json", action="store_true", help="print the measurement as JSON")
    args = parser.parse_args()
    result = analyse(args.sample, args.run, json.loads(args.walk.read_text()), args.session)
    print(json.dumps(result, indent=2) if args.json else render(result))
    sys.exit(0 if result["valid"] else 1)


if __name__ == "__main__":
    main()
