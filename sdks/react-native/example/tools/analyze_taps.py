#!/usr/bin/env python3
"""BLE-726: reads collector runs (requests.jsonl) and prints the interaction events
of each run, one line per tap or scroll, in order.  usage: analyze_taps.py <run-dir>..."""
import json
import sys


def interactions(run):
    ev = []
    for line in open(f"{run}/collector/requests.jsonl"):
        r = json.loads(line)
        if r["path"] == "/v1/events/batch":
            ev += r["body"]["events"]
    ev = [e for e in ev if e["eventType"] == "interaction"]
    ev.sort(key=lambda e: (e["sessionId"], e["atMs"]))
    return ev


def row(e):
    a = e.get("targetAnchor") or {}
    p = e.get("payload") or {}
    pos = p.get("position") or {}
    return dict(gesture=e.get("gesture"), route=e.get("routeKey"), fp=e.get("targetFingerprint"),
                tagfp=a.get("tagFingerprint"), path=a.get("canonicalPath"), role=a.get("role"),
                wtype=a.get("widgetType"), conf=a.get("fingerprintConfidence"), tag=a.get("tag"),
                actions=a.get("actions"),
                why=p.get("failureReason") or e.get("failureReason") or e.get("targetFailure"),
                x=round(pos.get("xNorm", -1), 2), y=round(pos.get("yNorm", -1), 2),
                keys=sorted(e.keys()))


if __name__ == "__main__":
    for run in sys.argv[1:]:
        print("==", run)
        for e in interactions(run):
            r = row(e)
            print(f"{r['gesture']:7} {r['route'] or '-':18} {r['fp'] or '-':16} {r['conf'] or '-':6} "
                  f"{r['wtype'] or '-':10} {r['role'] or '-':9} tag={r['tag']} why={r['why']} "
                  f"{r['path']}  @({r['x']},{r['y']})")
