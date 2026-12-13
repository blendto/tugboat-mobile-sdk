#!/usr/bin/env python3
"""Measures one nested navigator walk (BLE-926) from a capture collector run.

    python3 tool/dev/nested-nav-walk/analyze_walk.py <sample> <collector-out-dir> [--json]

`<sample>` is android-views, swiftui or flutter. Reads `requests.jsonl`
written by tool/dev/capture-collector, takes the newest session that has
taps (or `--session <id>`), and lines its taps up with the steps of
`walk.json` (one tap per step, in order, by `atMs`). Every route_change
between a step's tap and the next tap counts as caused by that tap.

For each one it prints the changed navigator (the engine id, from the
`routeStack` entry of the new route, and the sample's navigator from
`walk.json`), the tap's navigator (the one holding the step's `tapScreen`),
how they are related, and whether the route_change names the tap as its
`causeEventId`. The wire format carries no `parentNavigatorId`, so the tree
comes from `walk.json`.

It also counts `session_start` (session posts, and route changes with
`navigation: session_start`), lists the route changes before the first tap,
and every `route_push` that is the first route a navigator showed in the
session (BLE-928).

Standard library only.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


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
    notes: list[str] = []
    if len(taps) != len(steps):
        notes.append(f"{len(taps)} taps recorded for {len(steps)} steps; steps are matched to taps in order")

    rows: list[dict] = []
    startup: list[dict] = []
    first_pushes: list[dict] = []
    seen_navigators: set[str] = set()
    seeds = 0
    step_i: int | None = None
    for ev in events:
        if is_tap(ev):
            step_i = 0 if step_i is None else step_i + 1
            continue
        if ev.get("eventType") != "route_change":
            continue
        nav = engine_navigator(ev)
        navigation = ev.get("navigation")
        logical = tree.of(ev.get("route"))
        step_no = None if step_i is None else step_i + 1
        if navigation == "session_start":
            seeds += 1
        if nav not in seen_navigators:
            seen_navigators.add(nav)
            if navigation == "route_push":
                first_pushes.append({"navigatorId": nav, "navigator": logical, "route": ev.get("route"), "atMs": ev.get("atMs"), "step": step_no})
        if step_i is None:
            startup.append({"navigation": navigation, "route": ev.get("route"), "navigatorId": nav, "navigator": logical, "atMs": ev.get("atMs")})
            continue
        tap = taps[step_i]
        step = steps[step_i] if step_i < len(steps) else {"step": step_no, "case": "extra tap", "tapScreen": None}
        tap_nav = tree.of(step.get("tapScreen"))
        cause = ev.get("causeEventId")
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
            "linked": cause is not None and cause == tap.get("id"),
            "causeEventId": cause,
            "dtMs": (ev.get("atMs") or 0) - (tap.get("atMs") or 0),
        })

    steps_without_change = [s["step"] for i, s in enumerate(steps) if not any(r["step"] == s["step"] for r in rows)]
    return {
        "sample": sample,
        "run": str(run),
        "session": session,
        "taps": len(taps),
        "tapCausedRouteChanges": len(rows),
        "withCauseEventId": sum(1 for r in rows if r["linked"]),
        "stepsWithoutRouteChange": steps_without_change,
        "rows": rows,
        "sessionStartPosts": len(starts),
        "sessionStartRouteChanges": seeds,
        "startupRouteChanges": startup,
        "firstScreenPushes": first_pushes,
        "notes": notes,
    }


def render(r: dict) -> str:
    out = [f"{r['sample']}: session {r['session']} ({r['run']})", ""]
    out.append(f"Taps: {r['taps']}. Tap-caused route_change: {r['tapCausedRouteChanges']}, with causeEventId: {r['withCauseEventId']}.")
    if r["stepsWithoutRouteChange"]:
        out.append(f"Steps with no route_change: {', '.join(map(str, r['stepsWithoutRouteChange']))}.")
    out += [f"Note: {n}" for n in r["notes"]]
    out += [
        "",
        "| Step | Case | Tap screen (navigator) | Tap route / key | Change | Changed navigator | Relation | Cause | dt ms |",
        "|---|---|---|---|---|---|---|---|---|",
    ]
    for x in r["rows"]:
        out.append(
            f"| {x['step']} | {x['case']} | {x['tapScreen']} ({x['tapNavigator']}) | {x['tapRoute']} / {x['tapRouteKey']} | "
            f"{x['navigation']} {x['route']} | {x['changedNavigator']} ({x['changedNavigatorId'] or 'no routeStack'}) | {x['relation']} | "
            f"{'linked' if x['linked'] else '**none**'} | {x['dtMs']} |"
        )
    out += ["", f"session_start posts: {r['sessionStartPosts']}; route_change with navigation session_start: {r['sessionStartRouteChanges']}"]
    out.append("Route changes before the first tap:")
    out += [f"- {s['navigation']} {s['route']} on {s['navigator']} ({s['navigatorId']}) at {s['atMs']} ms" for s in r["startupRouteChanges"]]
    out.append(f"First route of a navigator recorded as route_push (BLE-928): {len(r['firstScreenPushes'])}")
    out += [f"- {p['route']} on {p['navigator']} ({p['navigatorId']}) at {p['atMs']} ms, step {p['step']}" for p in r["firstScreenPushes"]]
    return "\n".join(out)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("sample", choices=["android-views", "swiftui", "flutter"])
    parser.add_argument("run", type=Path, help="capture collector --out directory")
    parser.add_argument("--walk", type=Path, default=HERE / "walk.json")
    parser.add_argument("--session", help="sessionId (default: the newest session with taps)")
    parser.add_argument("--json", action="store_true", help="print the measurement as JSON")
    args = parser.parse_args()
    result = analyse(args.sample, args.run, json.loads(args.walk.read_text()), args.session)
    print(json.dumps(result, indent=2) if args.json else render(result))


if __name__ == "__main__":
    main()
