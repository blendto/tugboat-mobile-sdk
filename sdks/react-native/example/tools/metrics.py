#!/usr/bin/env python3
"""BLE-726: metrics over runs made by run-matrix.sh.
usage: metrics.py <runs-dir> <label>...   (labels: withid noid; each has -1..-N)

Steps (tap, tapat, tapxy, swipe) of steps.tsv are matched to interaction events by
order. Intended 'dead' taps (not on a control) are listed in DEAD."""
import glob
import json
import sys
from collections import defaultdict

from analyze_taps import interactions, row

DEAD = {"tap Order summary", "tapxy 160 232"}  # taps on plain text, not a control


def steps(run):
    out = []
    for line in open(f"{run}/steps.tsv"):
        _, s = line.rstrip("\n").split("\t", 1)
        if s.split(" ", 1)[0] in ("tap", "tapat", "tapxy", "swipe"):
            out.append(s)
    return out


def pair(run):
    st, ev = steps(run), [row(e) for e in interactions(run)]
    return st, ev


def main(base, labels):
    for label in labels:
        runs = sorted(glob.glob(f"{base}/{label}-*"))
        per_run = []
        for r in runs:
            st, ev = pair(r)
            per_run.append((st, ev))
        print(f"\n### {label}: {len(runs)} launches; steps={[len(s) for s, _ in per_run]} events={[len(e) for _, e in per_run]}")
        n_match = min(len(s) for s, _ in per_run)
        if any(len(s) != len(e) for s, e in per_run):
            print("WARNING: step/event counts differ; aligning by order up to the shorter")
        taps = [i for i, s in enumerate(per_run[0][0]) if not s.startswith("swipe")]
        total = spec = collapse = low = med = native = 0
        by_fp = defaultdict(set)
        for st, ev in per_run:
            for i in range(min(len(st), len(ev))):
                if st[i].startswith("swipe"):
                    continue
                e = ev[i]
                total += 1
                dead = st[i] in DEAD
                role = e["role"]
                if st[i].startswith("tap Navigate up"):
                    native += 1
                if dead:
                    collapse += 1 if role is None else 0
                elif role is not None:
                    spec += 1
                low += e["conf"] == "low"
                med += e["conf"] == "medium"
                by_fp[e["fp"]].add(st[i])
        controls = total - sum(1 for st, _ in per_run for s in st if s in DEAD)
        print(f"taps={total} (control taps={controls}); control taps resolved to an actionable view: {spec} ({100*spec/controls:.0f}%)")
        print(f"dead taps (plain text) that still resolved to something actionable: "
              f"{sum(1 for st, ev in per_run for i in range(min(len(st), len(ev))) if st[i] in DEAD and ev[i]['role'])}")
        print(f"confidence low={low} medium={med}  ({100*low/total:.0f}% low)")
        print(f"native-chrome taps (Navigate up): {native}")
        coll = {fp: sorted(v) for fp, v in by_fp.items() if len(v) > 1}
        print(f"fingerprints shared by more than one intended target: {len(coll)} of {len(by_fp)} distinct")
        for fp, v in coll.items():
            print("   ", fp, v)
        # stability: same step index -> same fingerprint across launches
        stable = unstable = 0
        bad = []
        for i in range(n_match):
            fps = [ev[i]["fp"] for st, ev in per_run if i < len(ev)]
            if len(set(fps)) == 1:
                stable += 1
            else:
                unstable += 1
                bad.append((per_run[0][0][i], fps))
        print(f"step stability over launches: {stable} stable, {unstable} unstable of {n_match}")
        for b in bad:
            print("    unstable:", b)
        print("tagFingerprint present on", sum(1 for st, ev in per_run for e in ev if e["tagfp"]), "of", sum(len(ev) for _, ev in per_run))
        # table for launch 1
        st, ev = per_run[0]
        print("launch 1 detail:")
        for i in range(min(len(st), len(ev))):
            e = ev[i]
            print(f"  {st[i]:26} {e['fp']} {e['conf'] or '-':6} {e['role'] or '-':10} {e['path']}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
